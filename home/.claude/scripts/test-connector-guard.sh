#!/usr/bin/env bash
# connector-guard.sh の単体テスト。ツール名ごとの判定と、解釈できない入力で止まることを検証する
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GUARD="$SCRIPT_DIR/connector-guard.sh"
SETTINGS="$SCRIPT_DIR/../settings.json"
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
  out=$(printf '%s' "$1" | "$GUARD" 2>/dev/null)
  code=$?
  if [[ $code -ne 0 ]]; then echo "exit$code"; return; fi
  if [[ -z "$out" ]]; then echo pass; return; fi
  printf '%s' "$out" | jq -r '.hookSpecificOutput.permissionDecision // "pass"'
}

expect_tools() { # 期待 サーバー名 ツール名...
  local expected=$1 server=$2 tool payload
  shift 2
  for tool in "$@"; do
    # Mac 標準の bash 3.2 では、$(...) の中に直接書くと {} が展開されて JSON が壊れる
    payload="{\"tool_name\":\"mcp__claude_ai_${server}__${tool}\",\"tool_input\":{}}"
    check "$server/$tool" "$expected" "$(decide "$payload")"
  done
}

# 読み取り
expect_tools pass Gmail get_message get_thread get_draft list_drafts list_labels search_threads download_gmail_attachment
expect_tools pass Google_Calendar get_event list_calendars list_events search_events suggest_time
expect_tools pass Google_Drive search_files read_file_content download_file_content
expect_tools pass Notion notion-fetch notion-search notion-memory-search notion-get-context notion-get-comments \
  notion-query-data-sources notion-list-pages notion-view-version notion-download-attachment notion-calendar-list-events

# 人の確認を通す
expect_tools ask Gmail create_draft update_draft
expect_tools ask Notion notion-create-pages notion-update-page
expect_tools ask Google_Drive authenticate complete_authentication

# 止める
expect_tools deny Gmail send_message reply forward trash_message trash_thread delete_draft delete_label \
  mark_message_spam label_thread update_message_labels
expect_tools deny Google_Calendar create_event update_event delete_event respond_to_event
expect_tools deny Notion notion-delete-pages notion-delete-databases notion-move-pages notion-restore-version \
  notion-create-comment notion-update-data-source notion-calendar-create-events notion-calendar-cancel-events
# まだ使うと決めていないコネクタは、名前の付け方が違えば読み取りも止まる
expect_tools deny Slack slack_send_message slack_read_channel
expect_tools deny Atlassian createJiraIssue getJiraIssue

# 後から増えたツール: 読み取りの語で始まっても、変更の語を含むなら止める
expect_tools deny Gmail get_or_create_label list_and_delete_threads brand_new_tool
# 変更の語がほかの単語の一部にあるだけなら読み取りとして通す
expect_tools pass Google_Drive list_recently_updated_files get_shared_drive
# 変更案を読むだけのツール。edit は名詞なので止めない
expect_tools pass Notion notion-get-suggested-edit
# __ が余分にあると、サーバー名とツール名の境目が決まらないので止める
expect_tools deny Foo__Get wipe
expect_tools deny Foo wipe__get_item

# 別サービスで同名のツールは、確認ではなく止める
expect_tools deny Slack create_draft

# 対象外: claude.ai のコネクタでない物
check "context7 は対象外" pass "$(decide '{"tool_name":"mcp__context7__query-docs","tool_input":{}}')"
check "Bash は対象外" pass "$(decide '{"tool_name":"Bash","tool_input":{"command":"ls"}}')"

# Claude Docs は自分のアカウント内の文書だけを扱うので、作成と更新も通す。削除と知らないツールは止める
expect_tools pass Claude_Docs guide read query export create update batch
expect_tools deny Claude_Docs delete brand_new_tool Other__send_message

# 入力の本文にツール名が書かれていても影響されない
check "本文中の tool_name を拾わない" deny \
  "$(decide '{"tool_input":{"body":"\"tool_name\":\"mcp__claude_ai_Gmail__get_message\""},"tool_name":"mcp__claude_ai_Gmail__send_message"}')"

# 解釈できない入力では止める
check "壊れた JSON" exit2 "$(decide '{"tool_name":')"
check "空の入力" exit2 "$(decide '')"
check "tool_name が無い" exit2 "$(decide '{"tool_input":{}}')"
check "tool_name が文字列でない" exit2 "$(decide '{"tool_name":["mcp__claude_ai_Gmail__send_message"]}')"

# launchd と同じ最小の PATH でも判定する
MINIMAL=$(printf '%s' '{"tool_name":"mcp__claude_ai_Gmail__send_message"}' \
  | env -i HOME="$HOME" PATH=/usr/bin:/bin "$GUARD" 2>/dev/null | jq -r '.hookSpecificOutput.permissionDecision')
check "最小の PATH" deny "$MINIMAL"

# settings.json に登録され、matcher がコネクタのツール名に当たる
MATCHED=$(jq -r '[.hooks.PreToolUse[] | select(any(.hooks[]; .command | endswith("/connector-guard.sh")))
  | .matcher as $m | "mcp__claude_ai_Gmail__send_message" | test($m)] | any' "$SETTINGS")
check "settings.json の登録" true "$MATCHED"

# 既定ではフックが落ちたり見つからなかったりしても操作が通るため、止める指定を必須にする
ON_FAILURE=$(jq -r '[.hooks.PreToolUse[].hooks[] | select(.command | endswith("/connector-guard.sh")) | .onFailure] | join(",")' "$SETTINGS")
check "フックの失敗時に止める指定" block "$ON_FAILURE"

echo "PASS=$PASS FAIL=$FAIL"
[[ $FAIL -eq 0 ]]
