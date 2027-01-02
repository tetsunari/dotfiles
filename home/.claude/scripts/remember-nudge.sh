#!/usr/bin/env bash
# Stop hook: 直近ターンに、Claude への教訓か、Vault に残す決定・調査の結論があるかを haiku で判定する。
# 判定は同期実行すると毎ターン数秒のブロッキングになるため(実測3.7〜6.2秒)、
# バックグラウンドへ投げて即座に終了し、結果は次ターンの UserPromptSubmit hook
# (inject-lessons.py)が pending ファイルを拾って通知する。
set -euo pipefail

export PATH="$PATH:/home/linuxbrew/.linuxbrew/bin"

STATE_DIR="${NUDGE_STATE_DIR:-$HOME/.claude/state}"
# 判定コマンド。テストからスタブに差し替えられるようにする(test-remember-nudge.sh)
NUDGE_CLAUDE_BIN="${NUDGE_CLAUDE_BIN:-claude}"
# 無い PC では Vault に保存しないので、提案もしない
VAULT_RULES="${NUDGE_VAULT_RULES:-$HOME/.claude/rules/vault.md}"

# ネスト実行(このスクリプトが呼ぶ claude -p 自体のStop hook)による無限再帰を防ぐ
[[ -n "${CLAUDE_REMEMBER_NUDGE_ACTIVE:-}" ]] && exit 0

INPUT=$(cat)
TRANSCRIPT=$(printf '%s' "$INPUT" | jq -r '.transcript_path // empty')
STOP_ACTIVE=$(printf '%s' "$INPUT" | jq -r '.stop_hook_active // "false"')
# 並べて動かしている別の会話に届かないよう、会話ごとに分ける
PENDING="$STATE_DIR/remember-nudge.$(printf '%s' "$INPUT" | jq -r '.session_id // "none"').pending"

[[ "$STOP_ACTIVE" == "true" ]] && exit 0
[[ -z "$TRANSCRIPT" || ! -f "$TRANSCRIPT" ]] && exit 0

TURN=$(jq -s '
  . as $all
  | ( [ range(0;length) | select(
        $all[.].type=="user" and ($all[.].isSidechain|not) and (($all[.].isMeta|not) or $all[.].isCompactSummary) and (
          ($all[.].message.content|type)=="string" or
          (($all[.].message.content|type)=="array" and ([$all[.].message.content[] | select(.type=="text")] | length > 0))
        )
      ) ] | last ) as $ui
  # 完了通知、! で打ったシェル、圧縮の要約は、ユーザーの発言ではない
  | if $all[$ui].isCompactSummary then error("summary") else . end
  | ($all[$ui].message.content | if type=="string" then . else ([.[] | select(.type=="text").text]|join("\n")) end) as $user_text
  | ( [ $all[($ui+1):][] | select(.type=="assistant") | .message.content[]? | select(.type=="text") | .text ] | join("\n") ) as $assistant_text
  | {user: $user_text, assistant: $assistant_text}
' "$TRANSCRIPT" 2>/dev/null) || exit 0

USER_TEXT=$(printf '%s' "$TURN" | jq -r '.user // empty' 2>/dev/null) || exit 0
ASSISTANT_TEXT=$(printf '%s' "$TURN" | jq -r '.assistant // empty' 2>/dev/null) || exit 0

[[ -z "$USER_TEXT" && -z "$ASSISTANT_TEXT" ]] && exit 0
NOT_USER='^[[:space:]]*(<task-notification|<bash-|<agent-message|\[SYSTEM NOTIFICATION|Another Claude session sent a message)'
[[ "$USER_TEXT" =~ $NOT_USER ]] && exit 0

# 既に/remember提案済みなら判定不要(定型の提案文言のみで判定し、単なる/remember言及と区別する)
[[ "$ASSISTANT_TEXT" == *"remember で記録"* ]] && exit 0

# ユーザーの回答待ち(y/n・承認確認・質問)で終わっている場合は判定しない。
# 作業はまだ途中であり、記録すべき学びは確定していない。ここで割り込むと
# ユーザーが回答したい問いが /remember 提案に置き換わってしまう。
# 末尾3行でy/n待ちを、最終行で疑問符終端を見る(本文中の疑問符での誤爆を避けるため)
TAIL3=$(printf '%s' "$ASSISTANT_TEXT" | grep -v '^[[:space:]]*$' | tail -3 || true)
LAST_LINE=$(printf '%s' "$TAIL3" | tail -1 || true)
if [[ "$TAIL3" =~ [yY]/[nN] ]] || [[ "$LAST_LINE" == *'?'* ]] || [[ "$LAST_LINE" == *'？'* ]]; then
  exit 0
fi

# 短い相槌・承認("y" "やる" "全部残す"等)だけのターンは記録すべき学びを含み得ないため
# 判定を省く(API呼び出しとコストの削減)。ただし短くても訂正・指示のシグナル語が
# あれば判定に回す。
if (( ${#USER_TEXT} < 20 )) && ! [[ "$USER_TEXT" =~ 違|間違|誤|ミス|ダメ|駄目|やめ|バグ|エラー|失敗|修正|直|覚え|記録|メモ|決め|決ま|採用|にする|調べ|比較|検討 ]]; then
  exit 0
fi

PROMPT=$(cat <<EOF
以下はユーザー発言とClaude応答のペアです。LESSON・VAULT・NO のどれか一語だけで答えてください。迷ったら NO。LESSON と VAULT の両方に当てはまるなら LESSON。

LESSON: 次のどれかに当てはまり、応答で記録も提案もされていない。
- ユーザーが、Claude の間違いや進め方を直した、または不満を述べた
- ユーザーが「覚えて」「記録して」と頼んだ
- Claude が自分のミスを認めていて、知っていれば防げた

VAULT: ユーザーの仕事や生活について、後で似た場面の判断に使える内容が、このやり取りで確定した。次のどちらか。
- ユーザーが選んだ決定で、理由も書かれている
- 調べて分かった結論で、根拠も書かれている

NO: それ以外。次のものも NO。
- 質問と、その説明だけのやり取り。Claude Code などのツールの使い方や機能の説明
- まだ決まっていない相談や提案
- コードの修正、テスト、PR、設定の変更などの作業の依頼と、その結果の報告

【ユーザー発言】
${USER_TEXT}

【Claude応答】
${ASSISTANT_TEXT}
EOF
)

mkdir -p "$STATE_DIR"
PROMPT_FILE=$(mktemp "$STATE_DIR/nudge-prompt.XXXXXX")
printf '%s' "$PROMPT" > "$PROMPT_FILE"

LESSON_NOTE="直前のやり取りに、Claude への教訓として /remember で記録すべき内容(訂正・明示指示・自覚した学び)が含まれている可能性があります。当てはまり、まだ提案していなければ、ユーザーに提案してください。当てはまらなければ、この判定には触れないでください。"
VAULT_NOTE="直前のやり取りに、Vault に残す決定か調査の結論が含まれている可能性があります。当てはまり、まだ記録も提案もしていなければ、返事の最後に、残す内容を1行で示し、/remember で記録するかを聞いてください。当てはまらなければ、この判定には触れないでください。"
[[ -f "$VAULT_RULES" ]] || VAULT_NOTE=""

# 判定はバックグラウンドで実行し、Stop hook 自体は即座に抜ける。
# --setting-sources "" --strict-mcp-config --system-prompt で hooks/MCP/CLAUDE.md を一切継承させない
# (継承させるとinject-lessons.py等の巻き込みやMCP接続でレイテンシ増大・出力形式が不安定化・ハングする問題があったため)
nohup bash -c '
  trap "rm -f \"$1\"" EXIT
  export CLAUDE_REMEMBER_NUDGE_ACTIVE=1
  # macOS には timeout コマンドが無いので、perl の alarm で20秒たったら止める
  # --no-session-persistence が無いと、発言の本文入りの会話記録が判定のたびに残る
  J=$(perl -e "alarm 20; exec @ARGV" "$3" -p "$(cat "$1")" --model haiku --output-format text --no-session-persistence \
    --setting-sources "" --strict-mcp-config \
    --system-prompt "あなたは分類器です。与えられた指示に厳密に従い、LESSON・VAULT・NO のどれか一語のみを出力してください。他の文章・説明・提案は一切書かないでください。" \
    2>/dev/null) || exit 0
  case "$J" in
    *LESSON*) NOTE="$4" ;;
    *VAULT*) NOTE="$5" ;;
    *) NOTE="" ;;
  esac
  [[ -n "$NOTE" ]] && printf "%s" "$NOTE" > "$2.tmp" && mv "$2.tmp" "$2" # 書きかけを読まれないようにする
  exit 0
' _ "$PROMPT_FILE" "$PENDING" "$NUDGE_CLAUDE_BIN" "$LESSON_NOTE" "$VAULT_NOTE" >/dev/null 2>&1 &
disown 2>/dev/null || true

exit 0
