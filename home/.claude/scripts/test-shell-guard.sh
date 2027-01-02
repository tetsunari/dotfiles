#!/usr/bin/env bash
# shell-guard.py の単体テスト。確認を出す操作と、日常の操作で出さないことを検証する(コマンドは実行しない)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GUARD="$SCRIPT_DIR/shell-guard.py"
SETTINGS="$SCRIPT_DIR/../settings.json"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
REPO="$HOME/project"
REAL_TMP=$(cd /tmp && pwd -P) # macOS では /private/tmp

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
expect ask "$REPO" 'pushd -n /tmp/a && rm -rf src'
expect pass "$REPO" 'rm a.txt'
expect pass "$REPO" 'rm -f a.txt'
expect pass "$REPO" "rm -rf /tmp/a $REAL_TMP/b/c"
expect pass "$REPO" 'rm -rf /tmp/a 2>/dev/null'
expect pass "$REPO" "S=$REAL_TMP/x/y; rm -rf \$S/h \"\$S\"/i"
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

# 確認の要る操作は、ほかの操作と分けて実行させる(確認を出すと、コマンド全体が auto モードの判定を通らないため)
expect deny "$REPO" 'rm -rf src && scp -r a host:/tmp/x'
expect deny "$REPO" 'rm -rf src; npm publish'
expect deny "$REPO" 'git push --force-with-lease && python3 deploy.py --prod'
expect deny "$REPO" 'git push --force && timeout 5 npm publish'
expect deny "$REPO" 'npm publish "$(git push --force)"'
expect ask "$REPO" '[ -d src ] && rm -rf src && echo done'
expect ask "$REPO" 'cd src && rm -rf a && ls'
expect ask "$REPO" 'rm -rf a; rm -rf b'
expect ask "$REPO" 'for d in a b; do rm -rf $d; done; echo done'

expect deny "$REPO" 'git push --force && echo done > README.md'
expect deny "$REPO" 'git push --force; git diff --output=README.md'
expect deny "$REPO" 'git push --force; rg --pre ./format x'
expect ask "$REPO" 'git push --force 2>&1 | tail -3'
expect ask "$REPO" 'git push --force && echo done > /dev/null'
expect ask "$REPO" 'git push --force && echo done > /tmp/a/log'

# 未コミットの変更を捨てる
expect ask "$REPO" 'git checkout HEAD src/file.ts'
expect pass "$REPO" 'git checkout -b feature origin/main'
expect pass "$REPO" 'git checkout -q main'
expect ask "$HOME" "cd $SCRIPT_DIR && git checkout test-shell-guard.sh"
expect ask /tmp/work 'git worktree remove --force ~/project'
expect ask "$REPO" 'git checkout -- .'
expect ask "$REPO" 'git checkout .'
expect ask "$REPO" 'git checkout -f main'
expect ask "$REPO" 'git restore .'
expect ask "$REPO" 'git restore --staged --worktree a.txt'
expect ask "$REPO" 'git switch --discard-changes main'
expect ask "$REPO" 'git stash drop'
expect ask "$REPO" 'git stash clear'
expect ask "$REPO" 'git worktree remove --force ../wt'
expect pass "$REPO" 'git restore --staged .'
expect pass "$REPO" 'git checkout main'
expect pass "$REPO" 'git checkout -b feature'
expect pass "$REPO" 'git stash'
expect pass "$REPO" 'git worktree remove ../wt'
expect pass /tmp/work 'git reset --hard HEAD'
expect pass "$REPO" 'git -C /tmp/work clean -fdx'
expect pass "$REPO" 'cd "$(mktemp -d)" && git init -q && git reset --hard'
expect ask /tmp/work 'git -C ~/project reset --hard'

# GitHub の公開と設定
expect ask "$REPO" 'gh repo create foo --public=true --source=. --push'
expect ask "$REPO" 'gh repo sync --force=true'
expect ask "$REPO" 'gh api graphql --input payload.json'
expect ask "$REPO" 'gh api graphql -F query=@payload.graphql'
expect ask "$REPO" 'gh repo create foo --public --source=. --push'
expect ask "$REPO" 'gh repo sync --force'
expect ask "$REPO" 'gh secret set TOKEN --body x'
expect ask "$REPO" 'gh release upload v1 a.zip'
expect ask "$REPO" "gh api graphql -f query='mutation { deleteRef }'"
expect pass "$REPO" 'gh repo create foo --private'
expect pass "$REPO" 'gh secret list'

# 移動先が分からないときは、一時フォルダの中と読まない
expect ask "$REPO" "bash -c 'cd /tmp/a' && rm -rf src"
expect deny "$REPO" "bash -c 'npm publish' && rm -rf src"
expect deny "$REPO" "bash deploy.sh 'a b' && rm -rf src"
expect ask "$REPO" 'x="$(cd /tmp/a && pwd)"; rm -rf src'
expect ask "$REPO" 'ROOT=$(pwd); cd /tmp/w && ls; cd "$ROOT" && rm -rf out'
expect ask "$REPO" 'cd /tmp/w && ls && cd "$OLDPWD" && rm -rf out'
expect ask /tmp/work 'cd "$(git rev-parse --show-toplevel)" && rm -rf src'
expect pass "$REPO" 'cd "$X" && rm -rf /tmp/a/b'

# 文章の中のコマンド名では、確認を出さない
expect pass "$REPO" $'codex exec -s read-only "$(command cat <<\'EOF\'\n- `git push --force` の前に確認を出す\nEOF\n)" < /dev/null'
expect pass "$REPO" $'gh pr create --title "bash のフックを足す" --body "$(cat <<\'EOF\'\n- `rm -rf src` の前に確認する\nEOF\n)"'
expect pass "$REPO" $'gh pr create --title "python の更新" --body "$(cat <<\'EOF\'\ncurl -X POST https://example.com で試した\nEOF\n)"'
expect pass "$REPO" $'git commit -m \'fix: `git push --force` の前に確認する\''
expect pass "$REPO" "echo '\$(rm -rf src)'"
expect deny "$REPO" $'bash <<\'EOF\'\nrm -rf src\nEOF'
expect deny "$REPO" $'cat <<\'EOF\' | sh\nrm -rf src\nEOF'
expect ask "$REPO" "bash -c 'rm -rf src'"

# 日常の後片付けでは、確認を出さない
expect pass "$REPO" 'ls | xargs -r rm -f'
expect pass "$REPO" 'rm -rf node_modules ./packages/a/dist .next'
expect ask "$REPO" 'rm -rf node_modules src'
expect pass "$REPO" 'd=$(mktemp -d -t foo); rm -rf "$d"'
expect pass "$REPO" 'd=$(mktemp -d /tmp/foo.XXXXXX); rm -rf "$d"'
expect ask "$REPO" 'd=$(mktemp -d ~/foo.XXXXXX); rm -rf "$d"'
expect pass "$REPO" 'rm -rf "${TMPDIR:-/tmp}/foo"'

# 前置きのコマンドが付いても判定する
expect ask "$REPO" 'timeout 60 rm -rf src'
expect ask "$REPO" 'timeout -k 5 60 curl -X POST https://example.com'

expect ask "$REPO" "find . \\( -name '*.md' -o -name '*.txt' \\) -delete"
expect pass "$REPO" "find . \\( -name '*.md' -o -name '*.txt' \\) -print"

# 送信先と、送る内容
expect ask "$REPO" 'curl -G --data-urlencode q@data.txt https://example.com'
expect ask "$REPO" 'curl -G -d @data.txt https://example.com'
expect ask "$REPO" 'curl -d @a.txt http://localhost:3000 example.com'
expect ask "$REPO" 'curl -d @a.txt http://localhost:3000 "$URL"'
expect pass "$REPO" 'curl -G --data-urlencode q=a@example.com https://example.com'
expect pass "$REPO" 'curl -s --max-time 5 -H "Content-Type: application/json" --data @a.json http://localhost:3000/api.v1'
expect pass "$REPO" 'curl --silent http://127.0.0.1:8080/x -d a=1 -o out.json'

# 種類の違う確認は、1回で済ませずに分けさせる
expect deny "$REPO" 'git push --force && curl -d @a https://example.com'
expect ask "$REPO" 'git reset --hard && git clean -fd'

expect ask "$REPO" 'curl -d @a http://localhost:3000 --url https://example.com'
expect ask "$REPO" 'curl -d @a --url=https://example.com'
expect pass "$REPO" 'curl -d @a --url http://localhost:3000'
expect pass "$REPO" "curl -s --fail-with-body http://localhost:8080/api -d '{}'"

expect ask "$REPO" 'gh api graphql --field=query=@request.graphql'
expect ask "$REPO" 'gh api graphql -f query="$(cat request.graphql)"'
expect pass "$REPO" 'gh release create --help'
expect pass "$REPO" 'gh repo deploy-key list'
expect ask "$REPO" 'gh repo deploy-key add key.pub'

expect ask "$REPO" "git checkout 'src/*.ts'"
expect ask "$REPO" 'git rm -rf src'
expect pass "$REPO" 'git rm -r --cached -f src'
expect ask "$REPO" 'git -C /tmp/w stash clear'

# コメントは、コマンドとして読まない
expect ask "$REPO" $'# Discard local changes\ngit reset --hard'
expect ask "$REPO" $'# Don\'t keep local edits\ngit reset --hard\n# Don\'t remove untracked files'
expect pass "$REPO" "rm -rf /tmp/a/b # don't need src"
expect ask "$REPO" 'echo "a # b" && rm -rf src'
expect pass "$REPO" 'git log --grep "#12" # git push --force'

expect pass "$REPO" 'pushd /tmp/w && rm -rf out && popd'
expect ask "$REPO" 'pushd /tmp/w && popd && rm -rf out'
expect pass "$REPO" 'rm -rf node_modules/.cache .next/cache dist/*'
expect ask "$REPO" 'rm -rf dist/../src'

# Vault の確認(vault-guard.py)も、ほかの操作と分けさせる
# 規約の無い PC でも同じ結果になるよう、仮のホームで動かす
REAL_HOME="$HOME"
export HOME="$WORK/.home"
mkdir -p "$HOME/.claude/rules" && touch "$HOME/.claude/rules/vault.md"
V="$HOME/vault"
expect deny "$REPO" "git -C $V/shared push && npm publish"
expect deny "$REPO" "cd $V/shared && git add -A && git commit -m a && git push"
expect deny "$REPO" "git push --force && git -C $V/shared push"
expect pass "$REPO" "git -C $V/shared push"
expect pass "$REPO" "cd $V/shared && git status --short && git push"
expect pass "$REPO" "(o=\$(mktemp) && if codex exec -C $V \"見て\" < /dev/null > \"\$o.log\" 2>&1 && [ -s \"\$o\" ]; then cat \"\$o\"; else echo x; tail -20 \"\$o.log\"; exit 1; fi)"
expect ask "$REPO" "git -C $V/shared push --force"
expect deny "$REPO" "git -C $V/shared push --force-with-lease && git -C $V/work push --force-with-lease"
expect deny "$REPO" "for d in $V/shared $V/work; do git -C \"\$d\" push; done"
expect pass "$REPO" "bash -lc 'gh issue comment 1 -F $V/inbox/a.md'"
expect pass "$REPO" "for n in 1 2 3; do sleep 1; done; git -C $V/shared push"
wait
export HOME="$REAL_HOME"

# for の変数は、候補を全部試す
expect ask "$REPO" 'for d in /tmp/a src; do rm -rf "$d"; done'
expect ask "$REPO" 'for d in src /tmp/a; do rm -rf "$d"; done'
expect deny "$REPO" 'for d in src /tmp/a; do rm -rf "$d"; npm publish; done'
expect deny "$REPO" 'for d in /tmp/a src; do rm -rf "$d"; done; npm publish'
expect pass "$REPO" 'for d in /tmp/a /tmp/b; do rm -rf "$d"; done'
expect ask "$REPO" $'cat > /tmp/a <<EOF\n$(rm -rf src)\nEOF'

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
