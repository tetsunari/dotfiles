#!/usr/bin/env bash
# PreToolUse(Bash) hook: gh pr create / gh pr ready / glab mr create の前に japanese-tech-writing の実行を要求する
# 実行済み判定はセッション transcript に japanese-tech-writing の呼び出し記録があるか（その後の本文変更は見ない）
# jq 不在時は素通し（fail-open）
set -uo pipefail

INPUT=$(cat)
CMD=$(echo "$INPUT" | jq -r '.tool_input.command // ""' 2>/dev/null) || exit 0

# 検索語や JSON に書かれただけの文字列では止めないよう、コマンドが始まる位置だけを見る。
# バッククォートの直後は対象にしない（コミットメッセージの Markdown と区別できないため）。
# 引用符の中でも ; や ( の直後なら止まる。引用符の中を無視すると "$(...)" で PR を作るコマンドを見逃すため、止まる側に倒す。
S='[[:space:]]'
START="(^|[;&|({]|(^|$S)(if|elif|while|until|then|do|else)$S|(ba|z)?sh$S+-[a-z]*c$S+[\"'])$S*"
OPTS="(-[uk]$S+[^[:space:]]+$S+|-[^[:space:]]+$S+)*"
PREFIX="([A-Za-z_][A-Za-z0-9_]*=(\"[^\"]*\"|'[^']*'|[^[:space:]]*)$S+|(command|exec|env|time|nohup)$S+$OPTS|timeout$S+$OPTS[^[:space:]]+$S+|!$S+)*"
TARGET="([^[:space:]\"'=]*/)?(gh$S+pr$S+(create|ready)|glab$S+mr$S+create)([^[:alnum:]_-]|\$)"
if ! echo "$CMD" | command grep -qE "$START$PREFIX$TARGET"; then
  exit 0
fi

TRANSCRIPT=$(echo "$INPUT" | jq -r '.transcript_path // ""')

# [g] は hook 編集時に本パターン自体が transcript に載って誤判定するのを防ぐ
# dotfiles では home/.claude/skills のスキルが home:<名前> で呼ばれるため、接頭辞も受け付ける
if [[ -f "$TRANSCRIPT" ]] && command grep -qE '"skill":"(home:)?japanese-tech-writin[g]"|<command-name>/(home:)?japanese-tech-writin[g]</command-name>' "$TRANSCRIPT"; then
  exit 0
fi

echo "先に japanese-tech-writing スキルで PR/MR のタイトルと本文を推敲すること（「LLM っぽい表現の禁止」「冗長の排除」の節を当てる）" >&2
exit 2
