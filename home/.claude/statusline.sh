#!/bin/bash
# Claude Code Enhanced Status Line
# Model | Context | In/Out | Remaining | Compression | Rate limits

CLAUDE_DIR="$HOME/.claude"
USAGE_CACHE="$CLAUDE_DIR/.sl_usage_cache.json"
USAGE_CACHE_TTL=3600
FAIL_CACHE="$CLAUDE_DIR/.sl_usage_fail.json"
FAIL_COOLDOWN=300

input=$(cat)

# Extract data
model=$(echo "$input" | jq -r '.model.display_name // "Unknown"')
effort=$(echo "$input" | jq -r '.effort | if type == "object" then .level // "" else . // "" end')
context_size=$(echo "$input" | jq -r '.context_window.context_window_size // 200000')
used_pct=$(echo "$input" | jq -r '.context_window.used_percentage // 0')
session_id=$(echo "$input" | jq -r '.session_id // "unknown"')
total_cost=$(echo "$input" | jq -r '.cost.total_cost_usd // 0')
prompt_id=$(echo "$input" | jq -r '.prompt_id // ""')

# State files are per-session to avoid cross-session interference when
# multiple Claude Code windows/tabs run concurrently (see multi-process-state-management lesson)
LAST_STATE_FILE="$CLAUDE_DIR/.sl_last_state_${session_id}.json"
COMPRESS_FILE="$CLAUDE_DIR/.sl_compress_${session_id}.json"

current_used=$(awk "BEGIN {printf \"%.0f\", ($used_pct * $context_size) / 100}")
remaining_tokens=$((context_size - current_used))
[ "$remaining_tokens" -lt 0 ] && remaining_tokens=0
current_time=$(date +%s)

# Format number with k/M suffix
fmt() {
  local n=$1
  if [ "$n" -ge 1000000 ] 2>/dev/null; then
    awk "BEGIN {printf \"%.1fM\", $n/1000000}"
  elif [ "$n" -ge 1000 ] 2>/dev/null; then
    awk "BEGIN {printf \"%.1fk\", $n/1000}"
  else
    echo "${n:-0}"
  fi
}

# Session tracking
turn_base=$total_cost

if [ -f "$LAST_STATE_FILE" ]; then
  last_sid=$(jq -r '.sid // ""' "$LAST_STATE_FILE" 2>/dev/null)
  last_tok=$(jq -r '.tok // 0' "$LAST_STATE_FILE" 2>/dev/null)
  last_cost=$(jq -r '.cost // 0' "$LAST_STATE_FILE" 2>/dev/null)
  last_prompt=$(jq -r '.prompt // ""' "$LAST_STATE_FILE" 2>/dev/null)
  # Cost at the start of the current prompt: moves only when prompt_id changes.
  # Older Claude Code sends no prompt_id: fall back to the cost at the last redraw
  if [ -n "$prompt_id" ] && [ "$prompt_id" = "$last_prompt" ]; then
    turn_base=$(jq -r '.turn_base // .cost // 0' "$LAST_STATE_FILE" 2>/dev/null)
  else
    turn_base=$last_cost
  fi

  if [ "$session_id" != "$last_sid" ] || [ "$current_used" -lt "${last_tok:-0}" ]; then
    printf '{"sid":"%s","count":0,"last_used":%d}' "$session_id" "$current_used" > "$COMPRESS_FILE"
  fi
else
  printf '{"sid":"%s","count":0,"last_used":%d}' "$session_id" "$current_used" > "$COMPRESS_FILE"
fi

# Detect context compression (used_tokens drops significantly within same session)
compress_count=0
if [ -f "$COMPRESS_FILE" ]; then
  c_sid=$(jq -r '.sid // ""' "$COMPRESS_FILE" 2>/dev/null)
  c_count=$(jq -r '.count // 0' "$COMPRESS_FILE" 2>/dev/null)
  c_last=$(jq -r '.last_used // 0' "$COMPRESS_FILE" 2>/dev/null)

  if [ "$session_id" = "$c_sid" ]; then
    compress_count=$c_count
    if [ "$c_last" -gt 0 ] && [ "$current_used" -gt 0 ]; then
      drop=$((c_last - current_used))
      threshold=$((c_last / 5))
      if [ "$drop" -gt "$threshold" ] && [ "$drop" -gt 10000 ]; then
        compress_count=$((compress_count + 1))
      fi
    fi
    printf '{"sid":"%s","count":%d,"last_used":%d}' "$session_id" "$compress_count" "$current_used" > "$COMPRESS_FILE"
  fi
fi

# Turn cost (spent since the current prompt started)
turn_cost=$(awk "BEGIN {d=$total_cost - ${turn_base:-0}; if (d<0) d=0; printf \"%.4f\", d}")

# Update last state
printf '{"sid":"%s","tok":%d,"ts":%d,"cost":%s,"prompt":"%s","turn_base":%s}' "$session_id" "$current_used" "$current_time" "$total_cost" "$prompt_id" "${turn_base:-0}" > "$LAST_STATE_FILE"

# Prune stale per-session state files (older than 7 days) occasionally
# .sl_session_* is no longer written; kept here to clear out leftovers
if [ $((RANDOM % 50)) -eq 0 ]; then
  find "$CLAUDE_DIR" -maxdepth 1 -name '.sl_session_*.json' -o -name '.sl_last_state_*.json' -o -name '.sl_compress_*.json' 2>/dev/null | \
    xargs -r -I{} find {} -maxdepth 0 -mtime +7 -delete 2>/dev/null
fi

# Rate limits from stdin (Claude Code v2.1.80+)
usage_5h_pct=$(echo "$input" | jq -r '.rate_limits.five_hour.used_percentage // 0 | floor' 2>/dev/null || echo 0)
usage_7d_pct=$(echo "$input" | jq -r '.rate_limits.seven_day.used_percentage // 0 | floor' 2>/dev/null || echo 0)
usage_5h_reset=""
usage_7d_reset=""
has_rate_limits=$(echo "$input" | jq -e '.rate_limits' >/dev/null 2>&1 && echo 1 || echo 0)

# GNU date (Linux/WSL) takes -d @ts, BSD date (macOS) takes -r ts
fmt_ts() {
  TZ="Asia/Tokyo" date -d "@$1" "$2" 2>/dev/null || TZ="Asia/Tokyo" date -r "$1" "$2" 2>/dev/null
}

reset_5h_ts=$(echo "$input" | jq -r '.rate_limits.five_hour.resets_at // 0' 2>/dev/null || echo 0)
reset_7d_ts=$(echo "$input" | jq -r '.rate_limits.seven_day.resets_at // 0' 2>/dev/null || echo 0)
if [ "${reset_5h_ts:-0}" -gt 0 ] 2>/dev/null; then
  r=$(fmt_ts "$reset_5h_ts" "+%H:%M")
  [ -n "$r" ] && usage_5h_reset=" ⏰ ${r}"
fi
if [ "${reset_7d_ts:-0}" -gt 0 ] 2>/dev/null; then
  r=$(fmt_ts "$reset_7d_ts" "+%m/%d %H:%M")
  [ -n "$r" ] && usage_7d_reset=" ⏰ ${r}"
fi

# Prompt cache expiry (Claude Code v2.1.251+). Absent or null: show nothing
cache_str=""
cache_expires=$(echo "$input" | jq -r '.prompt_cache.expires_at // 0 | floor' 2>/dev/null || echo 0)
if [ "${cache_expires:-0}" -gt "$current_time" ] 2>/dev/null; then
  r=$(fmt_ts "$cache_expires" "+%H:%M")
  [ -n "$r" ] && cache_str=" │ 💾 〜${r}"
elif [ "${cache_expires:-0}" -gt 0 ] 2>/dev/null; then
  cache_str=" │ 💾 切れ"
fi

build_usage_bar() {
  local pct=$1
  local filled=$((pct / 10))
  [ "$filled" -gt 10 ] && filled=10
  local empty=$((10 - filled))
  local bar=""
  for ((i=0; i<filled; i++)); do bar+="▰"; done
  for ((i=0; i<empty; i++)); do bar+="▱"; done
  echo "$bar"
}

bar_5h=$(build_usage_bar "$usage_5h_pct")
bar_7d=$(build_usage_bar "$usage_7d_pct")

# Build progress bar
pct_int=$(awk "BEGIN {printf \"%.0f\", ${used_pct:-0}}" 2>/dev/null || echo "0")
filled=$((pct_int / 10))
[ "$filled" -gt 10 ] && filled=10
empty=$((10 - filled))
bar=""
for ((i=0; i<filled; i++)); do bar+="█"; done
for ((i=0; i<empty; i++)); do bar+="░"; done

# Performance zone indicator
# 200k is a fixed threshold: on a 1M window it is only 20%, so the percentage alone misses it
exceeds_200k=$(echo "$input" | jq -r '.exceeds_200k_tokens // false')
if [ "$pct_int" -ge 90 ]; then
  perf="🔴 Critical"
elif [ "$pct_int" -ge 70 ]; then
  perf="🟠 Warning"
elif [ "$exceeds_200k" = "true" ]; then
  perf="🟠 200k超"
elif [ "$pct_int" -ge 50 ]; then
  perf="🟡 Caution"
else
  perf="🟢 Good"
fi

# Build effort string
effort_str=""
# [ -n "$effort" ] && effort_str=" │ 💪 ${effort}"
effort_str=" │ 💪 ${effort}"

# Working directory and git branch
cwd_raw=$(echo "$input" | jq -r '.cwd // ""' 2>/dev/null)
[ -z "$cwd_raw" ] && cwd_raw="$PWD"
# starship [directory] 相当: HOME→~ / 直近3階層はフル / それより上は1文字（fish_style_pwd_dir_length=1）
format_dir() {
  local p=$1 home=$2 keep=3 root="" out="" seg i n
  case "$p" in "$home"|"$home"/*) p="~${p#"$home"}" ;; esac
  [ "${p:0:1}" = "/" ] && { root="/"; p=${p#/}; }
  IFS=/ read -ra segs <<< "$p"
  n=${#segs[@]}
  for ((i=0; i<n; i++)); do
    seg=${segs[i]}
    if [ $((n - i)) -gt "$keep" ]; then
      if [ "${seg:0:1}" = "." ]; then seg=${seg:0:2}; else seg=${seg:0:1}; fi
    fi
    out+="${out:+/}$seg"
  done
  echo "${root}${out}"
}
cwd_display=$(format_dir "$cwd_raw" "$HOME")
git_branch=$(git -C "$cwd_raw" rev-parse --abbrev-ref HEAD 2>/dev/null || echo "—")

# Output
# Line 1: Session context status + Prompt cache + Cost
# Line 2: Dir + Branch
# Line 3: Usage limits (Max) or Plan info (Pro)
if [ "$has_rate_limits" -eq 1 ]; then
  usage_line=$(printf "⏱ 5h [%s] %d%%%s │ 📅 7d [%s] %d%%%s" \
    "$bar_5h" "$usage_5h_pct" "$usage_5h_reset" \
    "$bar_7d" "$usage_7d_pct" "$usage_7d_reset")
else
  sub_type=$(jq -r '.claudeAiOauth.subscriptionType // "unknown"' "$HOME/.claude/.credentials.json" 2>/dev/null)
  usage_line="📋 Plan: ${sub_type}"
fi

session_cost_str=$(awk "BEGIN {printf \"\$%.4f\", $total_cost}")
turn_cost_str=$(awk "BEGIN {printf \"\$%.4f\", $turn_cost}")

printf "🤖 %s%s │ 📊 %s/%s %s %d%% %s │ 💡残%s%s │ 💰 %s (Δ%s/turn)\n📁 %s  🌿 %s\n%s" \
  "$model" \
  "$effort_str" \
  "$(fmt $current_used)" \
  "$(fmt $context_size)" \
  "$bar" \
  "$pct_int" \
  "$perf" \
  "$(fmt $remaining_tokens)" \
  "$cache_str" \
  "$session_cost_str" \
  "$turn_cost_str" \
  "$cwd_display" \
  "$git_branch" \
  "$usage_line"

