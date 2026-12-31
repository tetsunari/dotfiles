#!/bin/bash
# Claude Code Enhanced Status Line
# Model | Context | In/Out | Remaining | ETA | Compression | Burn Rate | Rate limits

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

# State files are per-session to avoid cross-session interference when
# multiple Claude Code windows/tabs run concurrently (see multi-process-state-management lesson)
SESSION_FILE="$CLAUDE_DIR/.sl_session_${session_id}.json"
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

# Session & burn rate tracking
burn_rate_str="--"
eta_str="--"
br_val=0
new_session=0

if [ -f "$LAST_STATE_FILE" ]; then
  last_sid=$(jq -r '.sid // ""' "$LAST_STATE_FILE" 2>/dev/null)
  last_tok=$(jq -r '.tok // 0' "$LAST_STATE_FILE" 2>/dev/null)
  last_cost=$(jq -r '.cost // 0' "$LAST_STATE_FILE" 2>/dev/null)

  if [ "$session_id" != "$last_sid" ] || [ "$current_used" -lt "${last_tok:-0}" ]; then
    new_session=1
    printf '{"ts":%d,"tok":0}' "$current_time" > "$SESSION_FILE"
    printf '{"sid":"%s","count":0,"last_used":%d}' "$session_id" "$current_used" > "$COMPRESS_FILE"
  fi
else
  new_session=1
  last_cost=0
  printf '{"ts":%d,"tok":0}' "$current_time" > "$SESSION_FILE"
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

# Turn cost (delta since last statusline invocation)
turn_cost="0.0000"
if [ "$new_session" -eq 0 ]; then
  turn_cost=$(awk "BEGIN {d=$total_cost - ${last_cost:-0}; if (d<0) d=0; printf \"%.4f\", d}")
fi

# Update last state
printf '{"sid":"%s","tok":%d,"ts":%d,"cost":%s}' "$session_id" "$current_used" "$current_time" "$total_cost" > "$LAST_STATE_FILE"

# Calculate burn rate & ETA
if [ -f "$SESSION_FILE" ]; then
  s_start=$(jq -r '.ts' "$SESSION_FILE" 2>/dev/null || echo "$current_time")
  elapsed=$((current_time - s_start))
  if [ "$elapsed" -gt 10 ] && [ "$current_used" -gt 0 ]; then
    br_val=$(awk "BEGIN {v=($current_used * 60.0) / $elapsed; printf \"%.0f\", v}")
    burn_rate_str="$(fmt "$br_val")/min"

    if [ "$br_val" -gt 0 ] 2>/dev/null; then
      eta_sec=$(awk "BEGIN {printf \"%.0f\", ($remaining_tokens * 60.0) / $br_val}")
      if [ "$eta_sec" -ge 3600 ] 2>/dev/null; then
        eta_str="$(awk "BEGIN {printf \"%.1f\", $eta_sec/3600}")h"
      elif [ "$eta_sec" -ge 60 ] 2>/dev/null; then
        eta_str="$(awk "BEGIN {printf \"%.0f\", $eta_sec/60}")min"
      else
        eta_str="${eta_sec}s"
      fi
    fi
  fi
fi

# Prune stale per-session state files (older than 7 days) occasionally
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
# Line 1: Session context status
# Line 2: Dir + Branch + Burn rate + Cost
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

printf "🤖 %s%s │ 📊 %s/%s %s %d%% %s │ 💡残%s │ ⏳~%s\n📁 %s  🌿 %s │ 🔥 %s%s │ 💰 %s (Δ%s/turn)\n%s" \
  "$model" \
  "$effort_str" \
  "$(fmt $current_used)" \
  "$(fmt $context_size)" \
  "$bar" \
  "$pct_int" \
  "$perf" \
  "$(fmt $remaining_tokens)" \
  "$eta_str" \
  "$cwd_display" \
  "$git_branch" \
  "$burn_rate_str" \
  "$cache_str" \
  "$session_cost_str" \
  "$turn_cost_str" \
  "$usage_line"

