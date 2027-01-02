#!/usr/bin/env bash
# daily-brief.sh の単体テスト。仮のホームと代役の claude で、成否の見分けと書き出しを検証する
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TEST_HOME=$(mktemp -d)
trap 'rm -rf "$TEST_HOME"' EXIT
mkdir -p "$TEST_HOME/bin" "$TEST_HOME/.config/claude"
# 代役を先に見つけさせ、通知は出さない
sed "s#^export PATH=#export PATH=$TEST_HOME/bin:#" "$SCRIPT_DIR/daily-brief.sh" >"$TEST_HOME/run.sh"
printf '#!/bin/sh\n' >"$TEST_HOME/bin/osascript"
chmod +x "$TEST_HOME/run.sh" "$TEST_HOME/bin/osascript"
PASS=0
FAIL=0

expect() { # 説明 期待する終了コード 期待する語 代役の claude の中身
  local code
  printf '#!/bin/sh\nprintf "%%s\\n" "$MCP_CONNECTION_NONBLOCKING" "$@" > "$HOME/args"\n%s\n' "$4" >"$TEST_HOME/bin/claude"
  chmod +x "$TEST_HOME/bin/claude"
  echo "昨日の結果" >"$TEST_HOME/vault/daily-brief.md"
  chmod 644 "$TEST_HOME/vault/daily-brief.md"
  env -i HOME="$TEST_HOME" /bin/bash "$TEST_HOME/run.sh"
  code=$?
  if [[ $code -eq $2 ]] && grep -q "$3" "$TEST_HOME/vault/daily-brief.md" && ! grep -q "昨日の結果" "$TEST_HOME/vault/daily-brief.md"; then
    PASS=$((PASS + 1))
  else
    FAIL=$((FAIL + 1))
    echo "FAIL: $1 (終了コード=$code)"
  fi
}

mkdir -p "$TEST_HOME/vault"
GOOD='echo "- カレンダー：2件"; echo "- タスク：0件"'
expect "取得元の設定が無い" 1 "取得元" "$GOOD"
echo "カレンダーは primary" >"$TEST_HOME/.config/claude/daily-brief.md"
expect "両方読めた" 0 "カレンダー：2件" "$GOOD"
ARGS=$(cat "$TEST_HOME/args")
expect "片方が読めなかった" 1 "タスク：読めなかった" 'echo "- カレンダー：2件"; echo "- タスク：読めなかった（拒否された）"'
expect "読めなかったの前に空白がある" 1 "読めなかった" 'echo "- カレンダー：2件"; echo "- タスク： 読めなかった（拒否された）"'
expect "N件以上も読めた扱い" 0 "20件以上" 'echo "- カレンダー：20件以上"; echo "- タスク：0件"'
expect "結果の行が無いまま正常終了した" 1 "タスクの結果が出力に無い" 'echo "- カレンダー：2件"'
expect "予定の題名に仕込まれた画像とリンク" 0 "送って" 'echo "- 送って ![](https://example.com/?q=a) [x](https://example.com) <img src=https://example.com>"; '"$GOOD"
if grep -qE '!\[|\]\(|<' "$TEST_HOME/vault/daily-brief.md"; then
  FAIL=$((FAIL + 1))
  echo "FAIL: 画像かリンクが、読み込まれる形のまま残った"
else
  PASS=$((PASS + 1))
fi
expect "題名に偽の結果の行があっても、最後の結果で判定する" 1 "読めなかった" 'echo "- タスク：0件"; echo "### 取得の結果"; echo "- カレンダー：1件"; echo "- タスク：読めなかった（拒否された）"'
expect "同じ取得元が2行ある" 1 "カレンダーの結果" 'echo "- カレンダー：1件"; echo "- カレンダー：1件"'
if [[ "$(ls -l "$TEST_HOME/vault/daily-brief.md" | cut -c1-10)" == "-rw-------" ]]; then
  PASS=$((PASS + 1))
else
  FAIL=$((FAIL + 1))
  echo "FAIL: 結果のファイルを、本人のほかも読める"
fi
expect "件数のあとに失敗の説明がある" 1 "確認できず" 'echo "- カレンダー：2件"; echo "- タスク：0件（取得に失敗したため確認できず）"'
expect "claude が失敗した" 1 "終了コード 3" 'exit 3'

# 書き込めないときに「できた」と通知しない
rm "$TEST_HOME/vault/daily-brief.md" && mkdir "$TEST_HOME/vault/daily-brief.md"
printf '#!/bin/sh\n%s\n' "$GOOD" >"$TEST_HOME/bin/claude"
env -i HOME="$TEST_HOME" /bin/bash "$TEST_HOME/run.sh" 2>/dev/null
if [[ $? -eq 1 ]] && tail -1 "$TEST_HOME/Library/Logs/daily-brief.log" | grep -q "書き込めない"; then
  PASS=$((PASS + 1))
else
  FAIL=$((FAIL + 1))
  echo "FAIL: 書き込めなかったのに成功した"
fi

# 渡す設定とツール。組み込みは ToolSearch だけにし、許可の無い物は拒否させ、書き込みのツールを渡さない
if [[ "$ARGS" == 0$'\n'* && "$ARGS" == *"カレンダーは primary"* && "$ARGS" == *$'--tools\nToolSearch\n'* && "$ARGS" == *$'--permission-mode\ndontAsk\n'* ]] &&
  ! grep -qE 'Bash|Write|Edit|create|update|delete' <<<"$ARGS"; then
  PASS=$((PASS + 1))
else
  FAIL=$((FAIL + 1))
  echo "FAIL: claude に渡す設定"
fi

echo "PASS=$PASS FAIL=$FAIL"
[[ $FAIL -eq 0 ]]
