#!/usr/bin/env bash
# PreToolUse hook: claude.ai のコネクタ(Gmail・Calendar・Notion 等)を許可リスト方式で判定する
# 読み取りは判定を返さず通常の許可判定に任せ、下書きとページの作成・更新は人に確認し、残りは止める
# 入力を解釈できないときは exit 2 で止める(素通しにすると送信や削除が通るため)
set -uo pipefail
# launchd から動くと Homebrew が PATH に無い。jq は Mac では /usr/bin、WSL2 では linuxbrew にある
export PATH="$PATH:/usr/bin:/bin:/opt/homebrew/bin:/home/linuxbrew/.linuxbrew/bin"

TOOL_NAME=$(jq -er '.tool_name | strings | select(. != "")' 2>/dev/null) || {
  echo "[connector-guard] ツール名を読み取れないため止めた" >&2
  exit 2
}

[[ "$TOOL_NAME" == mcp__claude_ai_* ]] || exit 0
NAME=${TOOL_NAME#mcp__claude_ai_}

respond() { # 判定 理由
  jq -n --arg decision "$1" --arg reason "[connector-guard] $2" '{hookSpecificOutput: {
    hookEventName: "PreToolUse", permissionDecision: $decision, permissionDecisionReason: $reason}}' || exit 2
  exit 0
}

case "$NAME" in
  # Claude Docs は自分のアカウント内の文書だけを扱い、外へ送信しない。削除は下の判定で止まる
  Claude_Docs__guide | Claude_Docs__export | Claude_Docs__create | Claude_Docs__update | Claude_Docs__batch) exit 0 ;;
  Gmail__create_draft | Gmail__update_draft | \
    Notion__notion-create-pages | Notion__notion-update-page | \
    Google_Drive__authenticate | Google_Drive__complete_authentication)
    respond ask "外部サービスに書き込む操作。内容を確かめてから許可する" ;;
  Google_Calendar__suggest_time | Notion__notion-memory-search) exit 0 ;;
esac

DENY_REASON="コネクタの送信・変更・削除は止めている。下書きか案を示し、操作はユーザーに任せる。別の手段で実行しない"

TOOL=${NAME#*__}
# __ が余分にあると、サーバー名とツール名の境目が決まらない
[[ "$TOOL" == *__* ]] && respond deny "$DENY_REASON"

TOOL=${TOOL#notion-}
TOOL=${TOOL#calendar-}
# 読み取りの語で始まり、変更の語を含まないものだけ通す
READ_WORDS='^(get|list|search|query|fetch|read|view|download)([_-]|$)'
WRITE_WORDS='[_-](and|or|create|update|delete|remove|send|set|add|move|reply|forward|share|trash|archive)([_-]|$)'
[[ "$TOOL" =~ $READ_WORDS && ! "$TOOL" =~ $WRITE_WORDS ]] && exit 0

respond deny "$DENY_REASON"
