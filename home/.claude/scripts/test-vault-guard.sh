#!/usr/bin/env bash
# vault-guard.py の単体テスト。仮のホームで、場所とコマンドごとの判定と、解釈できない入力で止まることを検証する
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GUARD="$SCRIPT_DIR/vault-guard.py"
SETTINGS="$SCRIPT_DIR/../settings.json"
TEST_HOME=$(mktemp -d)
trap 'rm -rf "$TEST_HOME"' EXIT
V="$TEST_HOME/vault"
mkdir -p "$TEST_HOME/.claude/rules"
touch "$TEST_HOME/.claude/rules/vault.md"
PASS=0
FAIL=0

check() { # 説明 期待 実際
  if [[ "$2" == "$3" ]]; then
    PASS=$((PASS + 1))
  else
    FAIL=$((FAIL + 1))
    echo "FAIL: $1 (期待=$2 実際=$3)"
  fi
}

# 判定なし(通常の許可判定に任せる)は pass、終了コード 0 以外は exitN と表す
decide() {
  local out code
  out=$(printf '%s' "$1" | HOME="$TEST_HOME" "$GUARD" 2>/dev/null)
  code=$?
  if [[ $code -ne 0 ]]; then echo "exit$code"; return; fi
  if [[ -z "$out" ]]; then echo pass; return; fi
  printf '%s' "$out" | jq -r '.hookSpecificOutput.permissionDecision // "pass"'
}

expect_file() { # 期待 パス
  local payload tool
  for tool in Edit Write; do
    payload=$(jq -n --arg t "$tool" --arg f "$2" '{tool_name: $t, cwd: "/tmp", tool_input: {file_path: $f}}')
    check "$tool $2" "$1" "$(decide "$payload")"
  done
}

expect_bash() { # 期待 cwd コマンド
  local payload
  payload=$(jq -n --arg d "$2" --arg c "$3" '{tool_name: "Bash", cwd: $d, tool_input: {command: $c}}')
  check "[$2] $3" "$1" "$(decide "$payload")"
}

# popd のあとも、pushd の移動先にいる物として止める
expect_bash deny "$V" 'pushd shared && popd -n && echo x > a.md'
expect_bash deny "$V" 'pushd shared && popd +1 && echo x > a.md'
expect_bash deny "$V" 'pushd shared && popd > a.md'

# ファイルの編集
expect_file ask "$V/shared/topics/a.md"
expect_file ask "$V/Shared/topics/a.md"
expect_file ask "$V/work/../shared/a.md"
expect_file ask "$V/./shared/a.md"
expect_file ask "$TEST_HOME/./vault//shared/a.md"
expect_file pass "$V/work/records/2027/a.md"
expect_file pass "$V/inbox/shared.md"
expect_file deny "$V/personal/.git/hooks/pre-push"
expect_file deny "$V/work/.git/config"
expect_file pass "$TEST_HOME/project/shared/a.md"
expect_file pass "$TEST_HOME/dotfiles/home/.claude/rules/vault.md"

# shared の書き換え。短いパスでも止める
expect_bash deny /tmp 'echo x > ~/vault/shared/a.md'
expect_bash deny /tmp 'echo x > "$HOME"/vault/shared/a.md'
expect_bash deny /tmp 'sed -i "" s/a/b/ ${HOME}/vault/shared/a.md'
expect_bash deny /tmp "rm $V/shared/a.md"
expect_bash deny "$V" 'echo x > shared/topics/a.md'
expect_bash deny "$V" 'echo x >shared/topics/a.md'
expect_bash deny "$V" 'echo x >>shared/topics/a.md'
expect_bash deny /tmp 'touch ~/Vault/Shared/a.md'
expect_bash deny /tmp 'touch ~/vault/./shared/a.md'
expect_bash deny "$V" 'mv inbox/memo.md shared/topics/'
expect_bash deny "$V" 'rm -rf ./shared'
expect_bash deny /tmp 'cd ~/vault && rm -rf shared/topics'
expect_bash deny "$V/work" 'cp a.md ../shared/a.md'
expect_bash deny "$V/shared" 'touch a.md'
expect_bash deny "$TEST_HOME" 'rm -rf vault/shared'
expect_bash deny "$TEST_HOME" 'echo x >vault/shared/a.md'
expect_bash deny "$TEST_HOME/project" 'cd ~ && echo x > vault/shared/a.md'
expect_bash deny "$TEST_HOME/project" 'cd $HOME; rm -rf ./vault/shared/topics'
expect_bash deny "$TEST_HOME/project" 'cd && rm -rf vault'
expect_bash deny /tmp 'cat ~/vault/shared/a.md > ~/vault/shared/b.md'
expect_bash deny /tmp 'rg --pre ./x.sh foo ~/vault/shared'
expect_bash deny /tmp 'git -C ~/vault/shared diff --output=a.md'
expect_bash deny /tmp 'git -C ~/vault/shared diff "--output=a.md"'
expect_bash deny /tmp 'git -C ~/vault/shared pull --ff-only && rm ~/vault/shared/a.md'
expect_bash deny /tmp 'git -C ~/vault/shared pull'
expect_bash deny /tmp 'git -C ~/vault/shared reset --hard'
expect_bash deny "$V/personal/drafts" 'cat /tmp/a.md >../../shared/a.md'
expect_bash deny /tmp 'git -C ~/vault/shared diff "--output=../../vault/shared/a.md"'
expect_bash deny /tmp 'D=~/vault/shared; rm $D/a.md'
expect_bash deny /tmp 'for r in work shared; do touch ~/vault/$r/a.md; done'
expect_bash deny /tmp 'bash -c "rm ~/vault/shared/a.md"'
expect_bash deny /tmp 'rg -l -0 a ~/vault | xargs -0 sed -i "" "s/a/b/g"'
expect_bash deny /tmp 'find ~/vault -name "*.md" -delete'
expect_bash deny "$V" 'rg -l a shared | xargs sed -i "" s/a/b/'
expect_bash deny /tmp "python3 - <<'X'
open('$V/shared/a.md', 'w')
X"

# Vault 全体の削除と移動
expect_bash deny /tmp 'rm -rf ~/vault'
expect_bash deny /tmp 'rm -rf ~/vault/*'
expect_bash deny /tmp 'mv ~/vault /tmp/old'
expect_bash deny "$TEST_HOME" 'rm -rf vault'
expect_bash deny "$V" 'rm -rf ./*'
expect_bash deny "$V" 'rm -rf work'
expect_bash deny /tmp 'rm -rf ~/vault/work'
expect_bash deny "$V/inbox" 'rm -rf ../work'
expect_bash deny "$TEST_HOME" 'rm -rf vault; echo done'
expect_bash deny "$V" 'mv work /tmp/old'
expect_bash pass "$TEST_HOME/project" 'cd ~/vault && mv inbox/memo.md work/'
expect_bash pass "$V" 'rm inbox/memo.md'
expect_bash pass "$V" 'mv inbox/memo.md work/'
expect_bash pass "$V/work" 'rm records/2027/a.md'

# 読み取りと、決まった git 操作
expect_bash pass /tmp 'rg -e 判断 -e 方針 ~/vault/shared/principles'
expect_bash pass /tmp 'command cat ~/vault/shared/topics/a.md'
expect_bash pass "$V" 'rg summary: work shared'
expect_bash pass "$V/shared" 'git status'
expect_bash pass /tmp 'rg -n "見積|工数" ~/vault/shared/principles 2>/dev/null | head -20'
expect_bash pass /tmp 'cd ~/vault/shared && git status'
expect_bash pass /tmp 'if [ -d ~/vault/shared/principles ]; then rg -n "summary:" ~/vault/shared/principles; fi'
expect_bash pass /tmp 'git -C ~/vault/shared pull --ff-only'
expect_bash pass /tmp 'git -C ~/vault/shared add -A'
expect_bash pass /tmp 'git -C ~/vault/shared commit -m "判断基準を足す"'
expect_bash ask /tmp 'git -C ~/vault/shared push'
expect_bash ask "$V" 'git -C shared push origin main'
expect_bash ask /tmp 'git -C ~/Vault/shared push'
expect_bash ask /tmp 'cd ~/vault && (cd personal && git status --short) && git -C shared push'

# push 前の検査を飛ばす操作
expect_bash deny /tmp 'git -C ~/vault/personal push --no-verify'
expect_bash deny "$V/personal" 'git push --no-verify origin main'
expect_bash deny /tmp 'git -C ~/vault/personal config core.hooksPath /dev/null'
expect_bash deny "$V/work" 'rm .git/hooks/pre-push'
expect_bash deny /tmp 'git -c core.hooksPath=/dev/null -C ~/vault/personal push'

# 読むだけの書き方は止めない
expect_bash pass /tmp 'for d in ~/vault/work ~/vault/shared; do git -C "$d" status --short; done'
expect_bash pass "$V" 'for d in work personal shared; do git -C $d log -1; done'
expect_bash pass "$V" $'# shared を読む\nrg summary: shared'
expect_bash pass /tmp 'cd ~/vault/shared && git status 2>&1 | head -5'
expect_bash pass /tmp 'git -C ~/vault/shared fetch -q && git -C ~/vault/shared rev-parse --abbrev-ref HEAD'
expect_bash pass /tmp 'git -C ~/vault/shared branch --show-current; git -C ~/vault/shared remote -v'
expect_bash pass /tmp 'gh pr create --title a --body "~/vault/shared の説明を足す"'
expect_bash pass /tmp 'stat ~/vault/shared/a.md; [[ -d ~/vault/shared ]]'
expect_bash deny /tmp 'for d in ~/vault/shared ~/vault/work; do rm "$d/a.md"; done'
expect_bash deny /tmp 'for r in shared work; do touch ~/vault/$r/a.md; done'
expect_bash deny "$V/work" 'for r in shared work; do touch ~/vault/$r/a.md; done'
expect_bash deny "$V/work" 'for r in shared/topics work; do touch ~/vault/$r/a.md; done'
expect_bash deny /tmp 'for d in ~/vault/work ~/vault/personal; do rm -rf "$d"; done'
expect_bash deny /tmp 'git -C ~/vault/shared branch -D main'
expect_bash deny /tmp 'git -C ~/vault/shared remote set-url origin x'
expect_bash deny /tmp 'echo "a # b" > ~/vault/shared/a.md'

# for の変数は、候補を全部試す
expect_bash deny /tmp 'for d in ~/vault/shared /tmp/shared; do rm -rf "$d"; done'
expect_bash deny /tmp 'for d in /tmp/a ~/vault/work /tmp/b; do rm -rf "$d"; done'
expect_bash deny /tmp 'for f in ~/vault/shared/topics/*.md; do sed -i "" s/a/b/ "$f"; done'
expect_bash ask /tmp 'for d in ~/vault/shared ~/vault/work; do git -C "$d" push; done'
expect_bash pass /tmp 'for d in work personal; do touch ~/vault/$d/records/a.md; done'
expect_bash deny /tmp 'for d in $(ls ~/vault); do touch ~/vault/$d/a.md; done'

expect_bash deny /tmp 'git -C ~/vault/shared remote -v remove origin'
expect_bash deny /tmp 'git -C ~/vault/shared fetch origin main:backup'

# GitHub の PR と Issue に、Vault の中身を載せる
expect_bash ask /tmp 'gh pr create --title a --body-file ~/vault/shared/a.md'
expect_bash ask /tmp 'gh issue comment 1 -F ~/vault/inbox/a.md'
expect_bash ask /tmp 'cat ~/vault/inbox/a.md | gh issue comment 1 -F -'
expect_bash ask /tmp 'gh issue comment 1 --body "$(cat ~/vault/work/a.md)"'
expect_bash deny /tmp 'cd ~/vault/shared && gh issue develop 1 --checkout'
expect_bash pass /tmp $'cat > /tmp/b.md <<\'EOF\'\n~/vault/shared の説明\nEOF\ngh pr create --title a --body-file /tmp/b.md'

# プログラムの中で組み立てたパス
expect_bash deny /tmp "python3 - <<'X'
from pathlib import Path
(Path.home() / \"vault\" / \"shared\" / \"a.md\").write_text('x')
X"
expect_bash deny /tmp "python3 -c \"import os; open(os.path.join(os.environ['HOME'], 'vault/shared/a.md'), 'w')\""
expect_bash deny /tmp "node -e \"fs.writeFileSync(os.homedir() + '/vault/shared/a.md', 'x')\""
expect_bash pass /tmp "python3 -c \"print('vault', 'work')\""

# agy と codex
expect_bash ask /tmp $'codex exec -s read-only "$(command cat <<\'EOF\'\n- ~/vault/shared の置き方を相談したい。git push はしない\nEOF\n)" < /dev/null'
expect_bash pass /tmp $'codex exec -s read-only "$(command cat <<\'EOF\'\nvault-guard.py を見て\nEOF\n)" < /dev/null'
expect_bash ask /tmp 'codex exec -s read-only -C ~/vault "見て"'
expect_bash ask "$V/work" 'agy --model x -p "見て"'
expect_bash ask /tmp 'cd ~/vault && codex'
expect_bash ask /tmp 'cat ~/vault/personal/drafts/a.md | codex exec -s read-only -'
expect_bash ask /tmp 'codex exec "次のファイルを見て：$HOME/vault/personal/drafts/a.md" < /dev/null'
expect_bash ask "$V/personal/drafts" 'python3 ~/.claude/skills/japanese-natural-writing/scripts/run_agy.py editor ../../inbox/job.json /tmp/o.json'
expect_bash ask "$TEST_HOME/dotfiles" 'codex exec -s read-only "~/vault/work を見て"'
expect_bash ask "$V/personal" 'python3 ~/.claude/skills/japanese-natural-writing/scripts/run_agy.py editor a.json b.json'
expect_bash pass "$TEST_HOME/dotfiles" 'codex exec -s read-only "計画を見て"'

# Vault と関係の無い操作、shared 以外の操作
expect_bash pass /tmp 'rm -rf shared/dist'
expect_bash pass "$TEST_HOME/project" 'echo x > shared/a.md'
expect_bash pass "$TEST_HOME" 'echo shared > a.md'
expect_bash pass "$TEST_HOME/project" 'cd infra/vault && rm -rf shared'
expect_bash pass "$TEST_HOME/project/tools" 'echo x >../vault/shared/a.md'
expect_bash pass "$TEST_HOME/dotfiles" 'git commit -m "~/vault/shared の説明を足す"'
expect_bash pass "$TEST_HOME/dotfiles" "cat > /tmp/codex-review/plan.md <<'X'
rm ~/vault/shared/a.md
X"
expect_bash pass "$TEST_HOME/project" 'git config core.hooksPath .githooks'
expect_bash pass /tmp 'rm -rf ~/vault-old'
expect_bash pass /tmp 'rm -rf ~/Program/knowledge-vault/shared'
expect_bash pass /tmp 'rg a ~/vault/work | head -5'
expect_bash pass "$V/personal" 'git push origin main'
expect_bash pass "$V/work" 'git add -A && git commit -m "記録"'

# 規約の無い PC では、新しい構造に書かせない。既存のフォルダと読み取りは止めない
rm "$TEST_HOME/.claude/rules/vault.md"
expect_file deny "$V/work/records/2027/a.md"
expect_file deny "$V/shared/a.md"
expect_file pass "$V/MTG/a.md"
expect_bash deny /tmp 'echo x > ~/vault/work/a.md'
expect_bash deny "$V" 'mkdir -p personal/records'
expect_bash deny "$V" 'echo x >work/a.md'
expect_bash deny /tmp 'git -C ~/vault/shared push'
expect_bash pass /tmp 'rg a ~/vault/work'
expect_bash pass "$V" 'echo x > MTG/a.md'
touch "$TEST_HOME/.claude/rules/vault.md"

# 候補の一部だけが分からない for
expect_bash deny /tmp 'for d in "$PWD" ~/vault/shared; do rm -f "$d/.DS_Store"; done'
expect_bash deny /tmp 'for d in ~/vault/shared "$PWD"; do rm -f "$d/.DS_Store"; done'
expect_bash ask /tmp 'for c in gemini codex; do $c exec "見て" < ~/vault/work/a.md; done'

expect_bash ask "$TEST_HOME/dotfiles" $'codex exec -s read-only - <<\'EOF\'\n../vault/work/a.md を読んで要約して\nEOF'
expect_bash ask /tmp 'cd ~/vault/shared && gh pr create --fill'
expect_bash ask /tmp $'body=$(cat ~/vault/inbox/a.md)\ngh issue comment 1 --body "$body"'

# 引用符の無い EOF の本文では、$() が実行される
expect_bash ask "$TEST_HOME/project" $'codex exec - <<EOF\n$(cat ../vault/work/a.md)\nEOF'
expect_bash ask /tmp $'codex exec - <<EOF\n見て $(cat "$HOME"/vault/work/a.md)\nEOF'
expect_bash deny /tmp $'cat > /tmp/a <<EOF\n$(rm -rf ~/vault/shared/topics)\nEOF'

# Vault が別の場所へのリンクでも判定する
LINKED="$TEST_HOME/linked"
mkdir -p "$LINKED/.claude/rules" "$LINKED/documents/shared"
touch "$LINKED/.claude/rules/vault.md"
ln -s "$LINKED/documents" "$LINKED/vault"
TEST_HOME="$LINKED" expect_bash deny /tmp 'echo x > ~/vault/shared/a.md'
TEST_HOME="$LINKED" expect_bash ask /tmp 'git -C ~/vault/shared push'
TEST_HOME="$LINKED" expect_bash ask "$LINKED/documents/shared" 'git push'
TEST_HOME="$LINKED" expect_bash deny "$LINKED/documents/shared" 'echo x > a.md'

# 対象外のツールと、解釈できない入力
check "Read" pass "$(decide '{"tool_name":"Read","tool_input":{"file_path":"/tmp/a"}}')"
check "空の入力" exit2 "$(decide '')"
check "壊れた JSON" exit2 "$(decide '{"tool_name":')"
check "コマンドの無い Bash" exit2 "$(decide '{"tool_name":"Bash","tool_input":{}}')"
check "パスの無い Edit" exit2 "$(decide '{"tool_name":"Edit","tool_input":{}}')"

# launchd と同じ最小の PATH でも判定できる
MINIMAL=$(jq -n '{tool_name: "Bash", cwd: "/tmp", tool_input: {command: "rm -rf ~/vault/shared"}}' |
  env -i HOME="$TEST_HOME" PATH=/usr/bin:/bin "$GUARD" | jq -r '.hookSpecificOutput.permissionDecision')
check "最小の PATH" deny "$MINIMAL"

# settings.json への登録
REGISTERED=$(jq -r '.hooks.PreToolUse[] | select(.hooks[].command | endswith("/vault-guard.py")) | "\(.matcher) \(.hooks[0].onFailure)"' "$SETTINGS")
check "settings.json への登録" '^(Edit|Write|Bash)$ block' "$REGISTERED"

echo "PASS=$PASS FAIL=$FAIL"
[[ $FAIL -eq 0 ]]
