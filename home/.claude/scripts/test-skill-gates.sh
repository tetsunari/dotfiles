#!/usr/bin/env bash
# ponytail-review-gate.sh と ja-writing-gate.sh の単体テスト。transcript の fixture で判定を検証する
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

PASS=0
FAIL=0

check() {
  local desc="$1" expected="$2" actual="$3"
  if [[ "$actual" == "$expected" ]]; then
    echo "PASS: $desc"
    PASS=$((PASS+1))
  else
    echo "FAIL: $desc (expected=$expected actual=$actual)"
    FAIL=$((FAIL+1))
  fi
}

skill_log() { printf '{"name":"Skill","input":{"skill":"%s"}}\n' "$1"; }
skill_log ponytail-review > "$TMP/review.jsonl"
skill_log home:ponytail-review > "$TMP/home-review.jsonl"
printf '<command-name>/home:ponytail-review</command-name>\n' > "$TMP/home-review-slash.jsonl"
skill_log not-ponytail-review > "$TMP/other-review.jsonl"
skill_log other:ponytail-review > "$TMP/plugin-review.jsonl"
skill_log japanese-tech-writing > "$TMP/writing.jsonl"
skill_log home:japanese-tech-writing > "$TMP/home-writing.jsonl"

# --- ponytail-review-gate.sh ---
review_gate() {
  jq -n --arg s "$1" --arg t "$TMP/$2" \
    '{hook_event_name:"PreToolUse", tool_input:{skill:$s}, transcript_path:$t}' \
    | "$SCRIPT_DIR/ponytail-review-gate.sh" >/dev/null 2>&1
  echo $?
}
review_gate_slash() {
  jq -n --arg s "$1" --arg t "$TMP/$2" \
    '{hook_event_name:"UserPromptExpansion", command_name:$s, transcript_path:$t}' \
    | "$SCRIPT_DIR/ponytail-review-gate.sh" >/dev/null 2>&1
  echo $?
}

check "未実行なら code-review を止める" 2 "$(review_gate code-review none)"
check "未実行なら codex-pr-review を止める" 2 "$(review_gate codex-pr-review none)"
check "未実行なら home:codex-pr-review も止める" 2 "$(review_gate home:codex-pr-review none)"
check "未実行なら /home:codex-pr-review の入力も止める" 2 "$(review_gate_slash home:codex-pr-review none)"
check "ponytail-review 実行済みなら通す" 0 "$(review_gate code-review review.jsonl)"
check "home:ponytail-review 実行済みなら通す" 0 "$(review_gate code-review home-review.jsonl)"
check "/home:ponytail-review 実行済みなら通す" 0 "$(review_gate code-review home-review-slash.jsonl)"
check "名前の末尾が同じだけの別スキルは実行済みと見なさない" 2 "$(review_gate code-review other-review.jsonl)"
check "他のプラグインの同名スキルは実行済みと見なさない" 2 "$(review_gate code-review plugin-review.jsonl)"
check "対象外のスキルは通す" 0 "$(review_gate tdd none)"

# --- ja-writing-gate.sh ---
writing_gate() {
  jq -n --arg c "$1" --arg t "$TMP/$2" '{tool_input:{command:$c}, transcript_path:$t}' \
    | "$SCRIPT_DIR/ja-writing-gate.sh" >/dev/null 2>&1
  echo $?
}

while IFS= read -r cmd; do
  check "止める: $cmd" 2 "$(writing_gate "$cmd" none)"
done <<'EOF'
gh pr create --fill
gh pr ready 12
glab mr create
cd repo && gh pr create --fill
git push; gh pr create
URL="$(gh pr create --fill)"
GH_TOKEN=x gh pr create
GH_TOKEN="$(cat t)" gh pr create
command gh pr create
timeout 60 gh pr create
timeout -k 5 60 gh pr create
/opt/homebrew/bin/gh pr create --fill
exec gh pr ready 12
env -u GH_TOKEN gh pr create
env -i PATH=/bin gh pr create
if ! gh pr create; then echo ng; fi
bash -c "gh pr create --fill"
zsh -ic 'gh pr create --fill'
EOF
check "止める: 2行目にある" 2 "$(writing_gate $'git push\n  gh pr create --fill' none)"

while IFS= read -r cmd; do
  check "通す: $cmd" 0 "$(writing_gate "$cmd" none)"
done <<'EOF'
gh pr view 12
gh pr create-foo
rg "gh pr create" home
rg -c "gh pr create" home
rg -u "gh pr create" home
echo '{"command":"gh pr create"}' | ./hook.sh
git commit -m "`gh pr create` の前に確認する"
EOF

check "japanese-tech-writing 実行済みなら通す" 0 "$(writing_gate 'gh pr create' writing.jsonl)"
check "home:japanese-tech-writing 実行済みなら通す" 0 "$(writing_gate 'gh pr create' home-writing.jsonl)"

echo "---"
echo "PASS=$PASS FAIL=$FAIL"
[[ "$FAIL" -eq 0 ]]
