#!/usr/bin/env bash
# inject-lessons.py の単体テスト。fixtureのlessonsディレクトリで注入判定を検証する
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK="$SCRIPT_DIR/inject-lessons.py"
FIXTURE_DIR=$(mktemp -d)
STATE_FIXTURE=$(mktemp -d)
trap 'rm -rf "$FIXTURE_DIR" "$STATE_FIXTURE"' EXIT

# レア語(zzzunique)を見出しに持つセクションと、無関係セクションを用意する。
# 実物の教訓と同じく、見出しの語はルール本文にも書く（見出しにだけ1回出る語は閾値に届かない）。
# スコアは IDF ベースなので、判定にはある程度のセクション数が要る。
{
  echo "# テスト用フィクスチャ"
  echo
  echo "### zzzunique zzzalpha zzzbeta zzzgamma な設定を変更するときの注意（テスト用）"
  echo "**count:** 1"
  echo "**ルール:** zzzunique zzzalpha zzzbeta zzzgamma のテスト用ルール本文"
  echo "**適用:** テスト用"
  echo "**背景:** zzzsecret 注入しない経緯の文"
  echo "**関連:** [[注入しないリンク]]"
  echo
  echo "### 本文だけに語がある見出し（テスト用）"
  echo "**ルール:** 見出しに無い語は本文に何度出ても採らない zzzbodyonly zzzbodytwo"
  echo
  echo "### 作成した資料の置き場（テスト用）"
  echo "**ルール:** 作成した資料は決まった場所に置く"
  echo
  echo "### cdk.context.json のキャッシュ（テスト用）"
  echo "**ルール:** cdk.context.json は自動更新されない"
  echo
} > "$FIXTURE_DIR/target.md"

{
  echo "### zzzcodebuild の buildspec と zzzmod-x.py を直すときの注意（テスト用）"
  echo "**ルール:** zzzcodebuild の buildspec と zzzmod-x.py の英字の境界判定用"
  echo
  echo "### 蠍座星雲を観る手順（テスト用）"
  echo "**ルール:** 蠍座星雲 の漢字の部分一致判定用"
  echo
} > "$FIXTURE_DIR/boundary.md"

# 直前の assistant 発言を模した transcript。1行目は tail 読みで切れた行を模す
RICH_TRANSCRIPT="$STATE_FIXTURE/rich.jsonl"
{
  echo 'ken":"切れた行"}'
  jq -nc '{type:"user",message:{role:"user",content:"zzzdelta"}}'
  jq -nc '{type:"assistant",message:{role:"assistant",content:[{type:"thinking",thinking:"無関係"}]}}'
  jq -nc '{type:"assistant",message:{role:"assistant",content:[{type:"text",text:"zzzalpha と zzzbeta を確認する"}]}}'
  jq -nc '{type:"assistant",message:{role:"assistant",content:[{type:"tool_use",name:"Bash",input:{command:"grep zzzgamma zzzunique"}}]}}'
  jq -nc '{type:"user",message:{role:"user",content:[{type:"tool_result",content:"ok"}]}}'
} > "$RICH_TRANSCRIPT"
WEAK_TRANSCRIPT="$STATE_FIXTURE/weak.jsonl"
jq -nc '{type:"assistant",message:{role:"assistant",content:[{type:"text",text:"zzzunique を見た"}]}}' > "$WEAK_TRANSCRIPT"

assistant_text() { jq -nc --arg t "$1" '{type:"assistant",message:{role:"assistant",content:[{type:"text",text:$t}]}}'; }
user_prompt() { jq -nc --arg t "$1" '{type:"user",message:{role:"user",content:$t}}'; }
tool_result() { jq -nc --arg t "$1" '{type:"user",message:{role:"user",content:[{type:"tool_result",content:$t}]}}'; }
STRONG="zzzalpha zzzbeta zzzgamma zzzunique"

OLD_TOPIC_TRANSCRIPT="$STATE_FIXTURE/old-topic.jsonl"
{ assistant_text "$STRONG"; user_prompt "別の話題"; assistant_text "了解"; } > "$OLD_TOPIC_TRANSCRIPT"
CURRENT_APPENDED_TRANSCRIPT="$STATE_FIXTURE/current-appended.jsonl"
{ assistant_text "$STRONG"; user_prompt "続けて"; } > "$CURRENT_APPENDED_TRANSCRIPT"
BIG_LINE_TRANSCRIPT="$STATE_FIXTURE/big-line.jsonl"
{ assistant_text "$STRONG"; tool_result "$(head -c 70000 /dev/zero | tr '\0' a)"; } > "$BIG_LINE_TRANSCRIPT"
BAD_TYPES_TRANSCRIPT="$STATE_FIXTURE/bad-types.jsonl"
{
  assistant_text "$STRONG"
  jq -nc '{type:"assistant",message:{content:[{type:"text",text:null}]}}'
  jq -nc '{type:"assistant",message:{content:[null]}}'
  jq -nc '{type:"assistant",message:{content:[{type:"tool_use",input:"文字列"}]}}'
} > "$BAD_TYPES_TRANSCRIPT"
LINE_SEPARATOR_TRANSCRIPT="$STATE_FIXTURE/line-separator.jsonl"
assistant_text $'zzzalpha zzzbeta zzzgamma zzzunique' > "$LINE_SEPARATOR_TRANSCRIPT"
EXCLUDED_TRANSCRIPT="$STATE_FIXTURE/excluded.jsonl"
{
  jq -nc --arg t "$STRONG" '{type:"assistant",message:{content:[{type:"thinking",thinking:$t}]}}'
  tool_result "$STRONG"
} > "$EXCLUDED_TRANSCRIPT"

for i in $(seq 1 60); do
  {
    echo "### 無関係なルール$i（テスト用）"
    echo "**count:** 1"
    # 実物の教訓と同程度の長さにする。短いと BM25 の長さ補正で対象側が不利になり閾値際で揺れる
    echo "**ルール:** 無関係な本文$i $(printf 'ここは埋め草の文です。%.0s' {1..20})"
    echo "**適用:** テスト用"
    echo
  } >> "$FIXTURE_DIR/noise.md"
done

PASS=0
FAIL=0

# $1=説明 $2=プロンプト $3=期待する種別(body|index|none) $4=transcript_path(省略可)
run_case() {
  local desc="$1" prompt="$2" expected="$3" transcript="${4:-}"
  local out actual
  out=$(jq -nc --arg p "$prompt" --arg t "$transcript" \
      '{prompt:$p} + (if $t == "" then {} else {transcript_path:$t} end)' \
    | INJECT_LESSONS_DIR="$FIXTURE_DIR" INJECT_STATE_DIR="$STATE_FIXTURE" "$HOOK" 2>/dev/null)
  if [[ -z "$out" ]]; then
    actual="none"
  else
    local ctx
    ctx=$(printf '%s' "$out" | jq -r '.hookSpecificOutput.additionalContext // empty')
    if [[ "$ctx" == 【学習済みルール索引* ]]; then actual="index"
    elif [[ "$ctx" == *"【関連しそうな学習済みルール】"* ]]; then actual="body"
    else actual="other"; fi
  fi
  if [[ "$actual" == "$expected" ]]; then
    echo "PASS: $desc"; PASS=$((PASS+1))
  else
    echo "FAIL: $desc (expected=$expected actual=$actual)"; FAIL=$((FAIL+1))
  fi
}

echo "--- 関連度による本文注入 / 索引フォールバック ---"
run_case "レア語が見出しに一致すれば本文を注入" "zzzunique の設定を変更したい" "body"
run_case "無関係な短文は索引にフォールバック" "やる" "index"
run_case "相槌だけでも索引は返す" "全部残す" "index"
run_case "空プロンプトは注入しない" "" "none"

echo "--- 通知のターン ---"
run_case "バックグラウンド完了通知では注入しない" \
  $'<task-notification>\n<summary>zzzunique completed (exit code 0)</summary>\n</task-notification>' "none"
run_case "SYSTEM NOTIFICATION では注入しない" "[SYSTEM NOTIFICATION] zzzunique done" "none"
run_case "サブエージェントの報告では注入しない" "Another Claude session sent a message: zzzunique" "none"
run_case "agent-message では注入しない" "<agent-message>zzzunique</agent-message>" "none"
run_case "本文の途中に通知タグがある通常の入力は注入する" "zzzunique の <task-notification> を調べる" "body"

echo "--- 直前のやり取りを材料にする ---"
run_case "短い入力でも直前の発言が関連すれば本文を注入" "続けて" "body" "$RICH_TRANSCRIPT"
run_case "直前の発言の一致が弱ければ索引のまま" "続けて" "index" "$WEAK_TRANSCRIPT"
run_case "transcript が無くても落ちない" "続けて" "index" "$STATE_FIXTURE/nonexistent.jsonl"
run_case "前のユーザー入力より古い発言は材料にしない" "続けて" "index" "$OLD_TOPIC_TRANSCRIPT"
run_case "今回の入力が transcript に書かれていても直前の発言を拾う" "続けて" "body" "$CURRENT_APPENDED_TRANSCRIPT"
run_case "64KB を超える行が末尾にあっても直前の発言を拾う" "続けて" "body" "$BIG_LINE_TRANSCRIPT"
run_case "型が想定外のブロックは飛ばして残りを使う" "続けて" "body" "$BAD_TYPES_TRANSCRIPT"
run_case "U+2028 を含む行も1行として読む" "続けて" "body" "$LINE_SEPARATOR_TRANSCRIPT"
run_case "thinking とツールの結果は材料にしない" "続けて" "index" "$EXCLUDED_TRANSCRIPT"
CTX=$(jq -nc --arg t "$RICH_TRANSCRIPT" '{prompt:"zzzcodebuild を直す",transcript_path:$t}' \
  | INJECT_LESSONS_DIR="$FIXTURE_DIR" INJECT_STATE_DIR="$STATE_FIXTURE" "$HOOK" \
  | jq -r '.hookSpecificOutput.additionalContext // empty')
if [[ "$CTX" == *"zzzcodebuild"* && "$CTX" != *"zzzalpha"* ]]; then
  echo "PASS: 入力だけで関連が決まるときは直前の発言で結果を変えない"; PASS=$((PASS+1))
else
  echo "FAIL: 直前の発言の教訓が入力の教訓に混ざった"; FAIL=$((FAIL+1))
fi

echo "--- 英字は単語の境目で一致させる ---"
run_case "英字は語の一部には一致しない" "zzzcode が終わった" "index"
run_case "英字は語全体なら一致する（末尾の句点は無視）" "zzzcodebuild." "body"
run_case "英字はファイル名の一部にも語の境目で一致する" "zzzmod-x を直す" "body"
run_case "漢字は教訓側の語の一部としても拾う" "星雲" "body"
run_case "漢字の複合語は 2 文字に分けた部分一致だけでは注入しない" "星雲観測" "index"
run_case "前に . が付く英字はファイル名の一部とみなし一致しない" "context を見る" "index"
run_case "ファイル名全体なら一致する" "cdk.context.json を見る" "body"
run_case "ありふれた語（作成）が見出しに当たっても注入しない" "作成したい" "index"
run_case "見出しに当たらない教訓は本文に珍しい語が複数当たっても採らない" "zzzbodyonly zzzbodytwo" "index"

echo "--- 注入する本文 ---"
CTX=$(jq -nc '{prompt:"zzzunique の設定"}' | INJECT_LESSONS_DIR="$FIXTURE_DIR" INJECT_STATE_DIR="$STATE_FIXTURE" "$HOOK" \
  | jq -r '.hookSpecificOutput.additionalContext // empty')
if [[ "$CTX" == *"**ルール:**"* && "$CTX" == *"**適用:**"* && "$CTX" != *"zzzsecret"* && "$CTX" != *"**count:**"* && "$CTX" != *"注入しないリンク"* ]]; then
  echo "PASS: ルールと適用だけを注入し、背景・count・関連は外す"; PASS=$((PASS+1))
else
  echo "FAIL: 注入本文の絞り込みが効いていない"; FAIL=$((FAIL+1))
fi
run_case "背景にしか無い語では注入しない" "zzzsecret" "index"

echo "--- 同じ会話での重複除外 ---"
# hook が実際に transcript へ残す形（attachment / hook_additional_context）を模す
injected_line() { jq -nc --arg c "$1" '{type:"attachment",attachment:{type:"hook_additional_context",hookEvent:"UserPromptSubmit",content:[$c]}}'; }
FIRST=$(jq -nc '{prompt:"zzzunique の設定"}' | INJECT_LESSONS_DIR="$FIXTURE_DIR" INJECT_STATE_DIR="$STATE_FIXTURE" "$HOOK" \
  | jq -r '.hookSpecificOutput.additionalContext')
INDEX=$(jq -nc '{prompt:"やる"}' | INJECT_LESSONS_DIR="$FIXTURE_DIR" INJECT_STATE_DIR="$STATE_FIXTURE" "$HOOK" \
  | jq -r '.hookSpecificOutput.additionalContext')
DONE_TRANSCRIPT="$STATE_FIXTURE/done.jsonl"
{ user_prompt "zzzunique の設定"; injected_line "$FIRST"; injected_line "$INDEX"; assistant_text "了解"; } > "$DONE_TRANSCRIPT"
run_case "注入済みの教訓は同じ会話で再注入しない" "zzzunique の設定をもう一度" "none" "$DONE_TRANSCRIPT"
run_case "索引も同じ会話では1回だけ" "やる" "none" "$DONE_TRANSCRIPT"
run_case "注入済みでない教訓は注入する" "zzzcodebuild を直す" "body" "$DONE_TRANSCRIPT"
DONE_THEN_TALK_TRANSCRIPT="$STATE_FIXTURE/done-then-talk.jsonl"
{ command cat "$DONE_TRANSCRIPT"; assistant_text "zzzcodebuild の buildspec と zzzmod-x を見た"; } > "$DONE_THEN_TALK_TRANSCRIPT"
run_case "入力で当たった教訓が注入済みなら、直前の発言から別の教訓を拾わない" "zzzunique の設定をもう一度" "none" "$DONE_THEN_TALK_TRANSCRIPT"
COMPACTED_TRANSCRIPT="$STATE_FIXTURE/compacted.jsonl"
{ command cat "$DONE_TRANSCRIPT"; jq -nc '{type:"system",subtype:"compact_boundary",content:"Conversation compacted"}'; assistant_text "compact_boundary という語を含む発言"; } > "$COMPACTED_TRANSCRIPT"
run_case "会話の圧縮より前の注入は数えず、再注入する" "zzzunique の設定をもう一度" "body" "$COMPACTED_TRANSCRIPT"
run_case "会話の圧縮のあとは索引も再び出す" "やる" "index" "$COMPACTED_TRANSCRIPT"
OTHER_HOOK_TRANSCRIPT="$STATE_FIXTURE/other-hook.jsonl"
{ injected_line $'別の hook の出力\n## target.md\n### zzzunique zzzalpha zzzbeta zzzgamma な設定を変更するときの注意（テスト用）'; } > "$OTHER_HOOK_TRANSCRIPT"
run_case "ほかの hook の出力は注入済みに数えない" "zzzunique の設定" "body" "$OTHER_HOOK_TRANSCRIPT"
PRE_COMPACT_TALK_TRANSCRIPT="$STATE_FIXTURE/pre-compact-talk.jsonl"
{ assistant_text "$STRONG"; jq -nc '{type:"system",subtype:"compact_boundary"}'; assistant_text "了解"; } > "$PRE_COMPACT_TALK_TRANSCRIPT"
run_case "会話の圧縮より前の発言は材料にしない" "続けて" "index" "$PRE_COMPACT_TALK_TRANSCRIPT"

echo "--- サイズ上限 ---"
BIG=$(printf 'zzzunique %.0s' $(seq 1 500))
run_case "長大プロンプトでも本文注入は成立する" "$BIG" "body"
SIZE=$(printf '%s' "{\"prompt\":$(printf '%s' "zzzunique の設定" | jq -Rs .)}" \
  | INJECT_LESSONS_DIR="$FIXTURE_DIR" INJECT_STATE_DIR="$STATE_FIXTURE" "$HOOK" \
  | jq -r '.hookSpecificOutput.additionalContext' | wc -c)
if (( SIZE <= 4000 )); then
  echo "PASS: 注入サイズが上限内 (${SIZE}B <= 4000B)"; PASS=$((PASS+1))
else
  echo "FAIL: 注入サイズが上限超過 (${SIZE}B)"; FAIL=$((FAIL+1))
fi

# 当たった教訓が1件で上限を超えるときは、何も出さずに終わらず索引で Read 先を示す
HUGE_DIR=$(mktemp -d)
{ echo "### zzzhuge な設定の注意（テスト用）"; printf '**ルール:** zzzhuge %s\n' "$(printf 'あ%.0s' $(seq 1 1500))"; } > "$HUGE_DIR/huge.md"
OUT=$(jq -nc '{prompt:"zzzhuge を直す"}' | INJECT_LESSONS_DIR="$HUGE_DIR" INJECT_STATE_DIR="$STATE_FIXTURE" "$HOOK" \
  | jq -r '.hookSpecificOutput.additionalContext // empty')
if [[ "$OUT" == 【学習済みルール索引* ]]; then
  echo "PASS: 上限を超える教訓だけが当たったときは索引を出す"; PASS=$((PASS+1))
else
  echo "FAIL: 上限を超える教訓だけが当たったときに索引が出ない"; FAIL=$((FAIL+1))
fi
rm -rf "$HUGE_DIR"

echo "--- 本文が全部空の教訓 ---"
EMPTY_DIR=$(mktemp -d); EMPTY_STATE=$(mktemp -d)
printf '### zzzempty 見出しだけ\n### zzzempty2 見出しだけ\n' > "$EMPTY_DIR/empty.md"
OUT=$(jq -nc '{prompt:"やる"}' | INJECT_LESSONS_DIR="$EMPTY_DIR" INJECT_STATE_DIR="$EMPTY_STATE" "$HOOK" \
  | jq -r '.hookSpecificOutput.additionalContext // empty')
if [[ "$OUT" == 【学習済みルール索引* && ! -e "$EMPTY_STATE/inject-lessons.log" ]]; then
  echo "PASS: 本文が全部空でも落ちずに索引を出す"; PASS=$((PASS+1))
else
  echo "FAIL: 本文が全部空の教訓で索引が出ない、またはエラーを記録した"; FAIL=$((FAIL+1))
fi
rm -rf "$EMPTY_DIR" "$EMPTY_STATE"

echo "--- remember-nudge の pending 回収 ---"
printf '%s' "テスト用の判定結果" > "$STATE_FIXTURE/remember-nudge.s-1.pending"
OUT=$(printf '%s' '{"session_id":"s-1","prompt":"やる"}' \
  | INJECT_LESSONS_DIR="$FIXTURE_DIR" INJECT_STATE_DIR="$STATE_FIXTURE" "$HOOK" \
  | jq -r '.hookSpecificOutput.additionalContext')
if [[ "$OUT" == *"テスト用の判定結果"* ]]; then
  echo "PASS: pending が注入に含まれる"; PASS=$((PASS+1))
else
  echo "FAIL: pending が注入に含まれない"; FAIL=$((FAIL+1))
fi
if [[ ! -f "$STATE_FIXTURE/remember-nudge.s-1.pending" ]]; then
  echo "PASS: 回収後に pending が削除される"; PASS=$((PASS+1))
else
  echo "FAIL: pending が残存している"; FAIL=$((FAIL+1))
fi

printf '%s' "通知中の判定結果" > "$STATE_FIXTURE/remember-nudge.s-1.pending"
printf '%s' '{"session_id":"s-1","prompt":"<task-notification>done</task-notification>"}' \
  | INJECT_LESSONS_DIR="$FIXTURE_DIR" INJECT_STATE_DIR="$STATE_FIXTURE" "$HOOK" >/dev/null
if [[ -f "$STATE_FIXTURE/remember-nudge.s-1.pending" ]]; then
  echo "PASS: 通知のターンでは pending を回収せず次の入力に残す"; PASS=$((PASS+1))
else
  echo "FAIL: 通知のターンで pending が消費された"; FAIL=$((FAIL+1))
fi

printf '%s' "古い判定結果" > "$STATE_FIXTURE/remember-nudge.s-1.pending"
# touch -d はGNU専用でmacOS(BSD)では失敗するため、python3でmtimeを2日前にする
python3 -c 'import os, sys, time; t = time.time() - 172800; os.utime(sys.argv[1], (t, t))' "$STATE_FIXTURE/remember-nudge.s-1.pending"
OUT=$(printf '%s' '{"session_id":"s-1","prompt":"やる"}' \
  | INJECT_LESSONS_DIR="$FIXTURE_DIR" INJECT_STATE_DIR="$STATE_FIXTURE" "$HOOK" \
  | jq -r '.hookSpecificOutput.additionalContext')
if [[ "$OUT" != *"古い判定結果"* ]]; then
  echo "PASS: 期限切れ pending は破棄される"; PASS=$((PASS+1))
else
  echo "FAIL: 期限切れ pending が注入された"; FAIL=$((FAIL+1))
fi

printf '%s' "別の会話の判定結果" > "$STATE_FIXTURE/remember-nudge.s-2.pending"
OUT=$(printf '%s' '{"session_id":"s-1","prompt":"やる"}' \
  | INJECT_LESSONS_DIR="$FIXTURE_DIR" INJECT_STATE_DIR="$STATE_FIXTURE" "$HOOK")
if [[ "$OUT" != *"別の会話の判定結果"* && -f "$STATE_FIXTURE/remember-nudge.s-2.pending" ]]; then
  echo "PASS: 別の会話の pending は回収しない"; PASS=$((PASS+1))
else
  echo "FAIL: 別の会話の pending を回収した"; FAIL=$((FAIL+1))
fi

echo "--- 異常入力でも落ちない ---"
for bad in 'garbage' '' '{"prompt":null}' '{}'; do
  if printf '%s' "$bad" | INJECT_LESSONS_DIR="$FIXTURE_DIR" INJECT_STATE_DIR="$STATE_FIXTURE" "$HOOK" >/dev/null 2>&1; then
    echo "PASS: 異常入力を安全に無視 [${bad:-空}]"; PASS=$((PASS+1))
  else
    echo "FAIL: 異常入力で非0終了 [${bad:-空}]"; FAIL=$((FAIL+1))
  fi
done

# hook は例外を握って exit 0 で黙るため、「何も出さない」ケースが落ちて通っていないかをログで見る
if [[ ! -e "$STATE_FIXTURE/inject-lessons.log" ]]; then
  echo "PASS: どのケースでも hook は例外を出していない"; PASS=$((PASS+1))
else
  echo "FAIL: hook が例外を記録した"; sed -n '1,20p' "$STATE_FIXTURE/inject-lessons.log"; FAIL=$((FAIL+1))
fi

echo
echo "PASS=$PASS FAIL=$FAIL"
[[ $FAIL -eq 0 ]]
