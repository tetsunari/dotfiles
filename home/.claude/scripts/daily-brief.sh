#!/usr/bin/env bash
# launchd から毎朝動かす。daily-brief スキルを無人で実行し、結果を ~/vault/daily-brief.md に上書きする
# Claude に渡すのは読み取りのツールだけ。ファイルへの書き込みは、このスクリプトが行う
# 有効にする手順は launchd/daily-brief.plist に書いてある
set -uo pipefail
umask 077
export PATH=/opt/homebrew/bin:/usr/bin:/bin

CONFIG="$HOME/.config/claude/daily-brief.md"
OUTPUT="$HOME/vault/daily-brief.md"
LOG="$HOME/Library/Logs/daily-brief.log"
TOOLS=ToolSearch,mcp__claude_ai_Google_Calendar__list_events,mcp__claude_ai_Notion__notion-fetch,mcp__claude_ai_Notion__notion-query-data-sources

finish() { # 終了コード 通知の文。予定やタスクの中身は通知に出さない
  echo "$(date '+%F %T') $2" >>"$LOG"
  osascript -e "display notification \"$2\" with title \"朝の確認\"" >/dev/null 2>&1
  exit "$1"
}
fail() { # 理由。昨日の結果を今日の物と取り違えないよう、ファイルも書き換える
  printf '# 朝の確認に失敗した（%s）\n\n%s\n' "$(date '+%F %H:%M')" "$1" >"$OUTPUT"
  finish 1 "失敗した：$1"
}

mkdir -p "$(dirname "$OUTPUT")" "$(dirname "$LOG")"
touch "$OUTPUT" "$LOG" && chmod 600 "$OUTPUT" "$LOG"
[[ -s "$CONFIG" ]] || fail "読んでよい取得元が ~/.config/claude/daily-brief.md に無い"

WORK=$(mktemp -d) && cd "$WORK" || fail "作業フォルダを作れない"
trap 'rm -rf "$WORK"' EXIT
TODAY=$(TZ=Asia/Tokyo date '+%Y-%m-%d')

# MCP_CONNECTION_NONBLOCKING=0 が無いと、接続を待たずに始まり、カレンダーと Notion が見えない
# macOS には timeout コマンドが無いので、perl の alarm で5分たったら止める
# CLAUDE_UNATTENDED は notify.sh の完了通知を止める。成否はこのスクリプトが通知する
RESULT=$(MCP_CONNECTION_NONBLOCKING=0 CLAUDE_REMEMBER_NUDGE_ACTIVE=1 CLAUDE_UNATTENDED=1 \
  perl -e 'alarm 300; exec @ARGV' claude -p "/daily-brief 今日は ${TODAY}。読んでよい取得元: $(cat "$CONFIG")" \
  --tools ToolSearch --allowedTools "$TOOLS" --permission-mode dontAsk --no-session-persistence \
  --model sonnet </dev/null 2>>"$LOG") || fail "claude が終了コード $? で止まった"

# 繋がらなくても claude は正常終了するので、取得元ごとの結果の行で成否を見る
# 予定やタスクの題名に似た行があっても取り違えないよう、最後の「取得の結果」より後ろだけを見る
STATUS=$(awk '/^### 取得の結果/ { text = "" } { text = text $0 "\n" } END { printf "%s", text }' <<<"$RESULT")
for source in カレンダー タスク; do
  [[ $(grep -c "^- ${source}：" <<<"$STATUS") -eq 1 ]] || fail "${source}の結果が出力に無いか、2つ以上ある"
done
# 予定の題名は外の人も書ける。Obsidian が開いただけで外へ読みに行く書き方（画像、HTML）と、リンクを崩す
sed -e 's/!\[/! [/g' -e 's/](/] (/g' -e 's/</＜/g' <<<"$RESULT" >"$OUTPUT" || finish 1 "結果のファイルに書き込めない"
[[ $(grep -cE '^- (カレンダー|タスク)：[0-9]+件(以上)?[[:space:]]*$' <<<"$STATUS") -eq 2 ]] || finish 1 "読めなかった取得元がある"
finish 0 "できた"
