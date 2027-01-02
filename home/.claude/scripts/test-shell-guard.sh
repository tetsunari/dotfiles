#!/usr/bin/env bash
# shell-guard.py の単体テスト。確認を出す操作と、日常の操作で出さないことを検証する(コマンドは実行しない)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GUARD="$SCRIPT_DIR/shell-guard.py"
SETTINGS="$SCRIPT_DIR/../settings.json"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
REPO="$HOME/project"

judge() { # 期待 cwd コマンド。結果は1行ずつ、並列で出す
  local out code actual=pass
  out=$(jq -n --arg d "$2" --arg c "$3" '{tool_name: "Bash", cwd: $d, tool_input: {command: $c}}' | "$GUARD" 2>/dev/null)
  code=$?
  [[ -n "$out" ]] && actual=$(printf '%s' "$out" | jq -r '.hookSpecificOutput.permissionDecision')
  [[ $code -ne 0 ]] && actual="exit$code"
  if [[ "$actual" == "$1" ]]; then echo PASS; else echo "FAIL: [$2] $3 (期待=$1 実際=$actual)"; fi
}
COUNT=0
expect() { # 期待 cwd コマンド
  COUNT=$((COUNT + 1))
  judge "$@" > "$WORK/$COUNT" &
  ((COUNT % 8)) || wait
}

# 再帰的な削除
expect ask "$REPO" 'rm -rf src'
expect ask "$REPO" 'rm -r -f ./src'
expect ask "$REPO" 'rm --recursive src'
expect ask "$REPO" '/bin/rm -fR src'
expect ask "$REPO" 'command rm -rf src'
expect ask "$REPO" 'cd /tmp/a && rm -rf ~/project'
expect ask "$REPO" 'rm -rf /tmp/a src'
expect ask "$REPO" 'rm -rf /tmp/../opt/x'
expect ask "$REPO" 'rm -rf /tmp'
expect ask "$REPO" 'rm -rf /tmp/*'
expect ask "$REPO" 'rm -rf "$DIR"'
expect ask "$REPO" 'if true; then rm -rf src; fi'
expect ask "$REPO" 'for d in a b; do rm -rf $d; done'
expect ask "$REPO" 'bash -c "rm -rf src"'
expect ask "$REPO" 'echo "$(rm -rf src)"'
expect ask "$REPO" 'ls | xargs rm -rf'
expect ask "$REPO" 'find . -name "*.ts" -delete'
expect ask "$REPO" 'find src -type d -exec rm -rf {} +'
expect ask "$REPO" 'pushd /tmp && popd && rm -rf src'
expect ask "$REPO" 'rm -rf "$(git rev-parse --show-toplevel)/src"'
expect pass "$REPO" 'pushd /tmp/a && rm -rf src'
expect pass "$REPO" 'rm a.txt'
expect pass "$REPO" 'rm -f a.txt'
expect pass "$REPO" 'rm -rf /tmp/a /private/tmp/b/c'
expect pass "$REPO" 'rm -rf /tmp/a 2>/dev/null'
expect pass "$REPO" 'S=/private/tmp/x/y; rm -rf $S/h "$S"/i'
expect pass "$REPO" 'd=$(mktemp -d); rm -rf "$d"'
expect pass "$REPO" 'd="$(mktemp -d)" && cd "$d" && rm -rf out'
expect pass /tmp/work 'rm -rf out'
expect pass "$REPO" 'find /tmp/a -name "*.log" -delete'
expect pass "$REPO" 'find . -name "*.ts"'
expect pass "$REPO" 'git rm -rq skills/old'

# Git
expect ask "$REPO" 'git push --force'
expect ask "$REPO" 'git push origin main -f'
expect ask "$REPO" 'git -C ~/other push --force-with-lease=main:abc origin main'
expect ask "$REPO" 'git push origin +main'
expect ask "$REPO" 'git push origin :old'
expect ask "$REPO" 'git push origin --delete old'
expect ask "$REPO" 'git push --mirror'
expect ask "$REPO" 'git reset -q --hard HEAD~1'
expect ask "$REPO" 'git clean -fdx'
expect ask "$REPO" 'git push origin $(git branch --show-current) --force-with-lease'
expect ask "$REPO" 'git -C $(git rev-parse --show-toplevel) reset --hard HEAD'
expect ask "$REPO" 'git -C "$(git rev-parse --show-toplevel)" clean -fd'
expect pass "$REPO" 'git push --dry-run --force-with-lease origin HEAD'
expect pass "$REPO" 'git push -n --delete origin old'
expect pass "$REPO" 'git push origin $(git branch --show-current)'
expect pass "$REPO" 'git push -u origin feature/a-f'
expect pass "$REPO" 'git push origin HEAD:main'
expect pass "$REPO" 'git push --follow-tags'
expect pass "$REPO" 'git reset HEAD a.txt'
expect pass "$REPO" 'git clean -fdn'
expect pass "$REPO" 'git commit -m "push --force と rm -rf src の説明"'
expect pass "$REPO" $'git commit -F - <<\'EOF\'\nrm -rf src\ngit push --force\nEOF'
expect pass "$REPO" 'echo "git reset --hard"'
expect pass "$REPO" 'rg "rm -rf" src'

# GitHub
expect ask "$REPO" 'gh repo delete a/b --yes'
expect ask "$REPO" 'gh repo edit --visibility public'
expect ask "$REPO" 'gh gist create a.txt'
expect ask "$REPO" 'gh -R a/b release create v1 --generate-notes'
expect ask "$REPO" 'gh release edit v1 --draft=false'
expect ask "$REPO" 'gh api -X DELETE repos/a/b'
expect ask "$REPO" 'gh api -XDELETE repos/a/b'
expect ask "$REPO" 'gh api --method=PATCH repos/a/b'
expect ask "$REPO" 'gh api repos/a/b/issues -f title=x'
expect pass "$REPO" 'gh pr create --title a --body-file b.md'
expect pass "$REPO" 'gh pr merge 1 --merge'
expect pass "$REPO" 'gh repo view'
expect pass "$REPO" "gh api 'repos/{owner}/{repo}' --jq .visibility"
expect pass "$REPO" 'gh api graphql -f query=x'
expect pass "$REPO" 'gh api -X GET search/issues -f q=x'

# 外部への送信
expect ask "$REPO" 'curl -d a=1 https://example.com'
expect ask "$REPO" 'curl -sd @a.txt https://example.com'
expect ask "$REPO" 'curl --data-binary @a https://example.com'
expect ask "$REPO" 'curl --json "{}" https://example.com'
expect ask "$REPO" 'curl -XPOST https://example.com'
expect ask "$REPO" 'curl -F f=@a https://example.com'
expect ask "$REPO" 'curl -T a https://example.com'
expect ask "$REPO" 'cat a | curl --data @- https://example.com'
expect ask "$REPO" 'curl -d a=1 "$URL"'
expect ask "$REPO" 'curl -d a=1 http://localhost:3000 https://example.com'
expect ask "$REPO" 'curl -d a=1 http://localhost.example.com'
expect ask "$REPO" 'wget --post-file=a https://example.com'
expect ask "$REPO" 'curl -sX DELETE https://example.com/items/1'
expect ask "$REPO" 'curl -sXPOST https://example.com'
expect ask "$REPO" 'wget --method=DELETE https://example.com'
expect pass "$REPO" 'curl -oindex.html https://example.com'
expect pass "$REPO" 'curl -sX GET https://example.com'
expect pass "$REPO" 'wget -qOdata.zip https://example.com'
expect pass "$REPO" 'curl -fsSL https://example.com -o a.zip'
expect pass "$REPO" 'curl -sS -H "Accept: text/html" https://example.com'
expect pass "$REPO" 'curl -I https://example.com'
expect pass "$REPO" 'curl -s -G https://example.com --data-urlencode q=x'
expect pass "$REPO" 'curl -X POST -d a=1 http://localhost:3000/api'
expect pass "$REPO" 'curl -d a=1 127.0.0.1:8080/x'
expect pass "$REPO" 'wget -q https://example.com/a.zip'

# 読み取れない書き方でも、確認が出る
expect ask "$REPO" "rm -rf src '閉じない引用符"
wait

# 判定できない入力では止まる
COUNT=$((COUNT + 1))
if printf 'x' | "$GUARD" >/dev/null 2>&1; [[ $? -eq 2 ]]; then echo PASS; else echo "FAIL: 壊れた入力で止まらない"; fi > "$WORK/$COUNT"
COUNT=$((COUNT + 1))
if jq -e '.hooks.PreToolUse[] | select(.matcher == "^Bash$") | .hooks[] | select((.command | endswith("/shell-guard.py")) and .onFailure == "block")' "$SETTINGS" >/dev/null; then
  echo PASS
else
  echo "FAIL: settings.json に、失敗したら止める形で登録されていない"
fi > "$WORK/$COUNT"

cat "$WORK"/* | grep '^FAIL' || true
PASS=$(cat "$WORK"/* | grep -c '^PASS$')
echo
echo "PASS=$PASS FAIL=$((COUNT - PASS))"
[[ $PASS -eq $COUNT ]]
