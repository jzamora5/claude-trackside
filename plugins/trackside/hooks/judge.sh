#!/usr/bin/env bash
# Stop, in the background: once a bound chat's context passes TRACKSIDE_JUDGE_TOKENS (default 300000; 0 turns it off),
# a cheaper model (TRACKSIDE_JUDGE_MODEL, default haiku) compares the chat's last messages with the track's files and
# the feature's DECISIONS.md, each cut at 40 KB, which keeps the prompt well within a small model's context even with
# five files. It runs again each time the context grows by TRACKSIDE_JUDGE_STEP (default 200000; 0 means once) within a
# compaction cycle, so a 1M chat is checked all the way up, and never once the chat has been offered a fresh one or is
# due that offer anyway. It runs as its own Claude Code process, so the chat spends nothing on it. Only findings whose
# quotes appear word for word, the chat's in its own replies and the track's in the file named, are kept for the prompt
# hook to show. Each run logs its counts, never the chat's text, to .state/judge-log. The defaults come from its first
# 12 runs (2026-10-26 to 10-30), which found real mistakes at 400-730K: 300K checks whether they start earlier, and a
# check every 200K more covers a 1M chat on its way up.
. "$(dirname "$0")/lib.sh"
here="$(cd "$(dirname "$0")" && pwd)"
line="${TRACKSIDE_JUDGE_TOKENS:-300000}"
[[ "$line" =~ ^[0-9]+$ ]] && [ "$line" -gt 0 ] || exit 0
[ -n "$binding" ] && [ -z "$worktree" ] && [ ! -f "$st/whole-$sid" ] || exit 0
read -r tokens model point <<<"$(context_usage "$transcript")"
[[ "${tokens:-}" =~ ^[0-9]+$ ]] && [ "$tokens" -ge "$line" ] || exit 0
c=$(compactions "$st" "$sid")
[ "$(cat "$st/offered-$sid" 2>/dev/null)" != "$c" ] || exit 0
step="${TRACKSIDE_JUDGE_STEP:-200000}"
[[ "$step" =~ ^[0-9]+$ ]] || step=200000
read -r jc jt 2>/dev/null < "$st/judged-$sid" || true
if [ "${jc:-}" = "$c" ]; then
  [[ "${jt:-}" =~ ^[0-9]+$ ]] || jt=0
  [ "$step" -gt 0 ] && [ "$tokens" -ge $(( jt + step )) ] || exit 0
fi
size_due "$st" "$sid" "$tokens" "$model" "${point:-}" "$(window_setting "$proj" "$model")" && exit 0
cli=$(command -v claude 2>/dev/null || printf '%s' "${CLAUDE_CODE_EXECPATH:-}")
[ -n "$cli" ] && [ -x "$cli" ] || exit 0
echo "$c $tokens" > "$st/judged-$sid"

w=$(mktemp -d "${TMPDIR:-/tmp}/trackside-judge.XXXXXX") || exit 0
trap 'rm -rf "$w"' EXIT
chat_messages "$transcript" > "$w/messages"
last=$(field .last_assistant_message)
# The reply that just ended was seen (2026-10) to reach the transcript only after this hook started, so it comes from
# the hook's input too.
[ -z "$last" ] || jq -n -c --arg x "${last:0:1500}" '{r: "ASSISTANT", x: $x}' >> "$w/messages"
norm() { tr -s ' \t\r\n' ' ' | tr -d '*`'; }
jq -r 'select(.r == "ASSISTANT") | .x' < "$w/messages" | norm > "$w/said"
{
  for f in "$keep/${binding%%/*}/FEATURE.md" "$keep/${binding%%/*}/DECISIONS.md" "$keep/$binding/CONTEXT.md" \
    "$keep/$binding/LESSONS.md" "$keep/$binding/STATE.md"; do
    [ -f "$f" ] || continue
    printf '=== FILE %s ===\n' "${f##*/}"; lines_within 40000 < "$f"; printf '\n'
    norm < "$f" > "$w/file-${f##*/}"
  done
  printf '=== CHAT ===\n'
  jq -r '"\(.r): \(.x)\n"' < "$w/messages"
} > "$w/prompt"
# Claude Code's docs say --tools "" doesn't remove MCP tools, and an MCP server was seen (2026-11) to connect on its own
# despite --strict-mcp-config.
out=$(cd "$w" && TRACKSIDE_CHILD=1 "$cli" -p --model "${TRACKSIDE_JUDGE_MODEL:-haiku}" --tools "" --disallowedTools "mcp__*" --strict-mcp-config \
  --no-session-persistence --disable-slash-commands --setting-sources "" --system-prompt-file "$here/judge.md" \
  < "$w/prompt" 2>/dev/null)

clean() { printf '%s' "$1" | norm | sed -e 's/^ *//' -e 's/ *$//' -e 's/^"//' -e 's/"$//'; }
raw=0; kept=0; found=""
while IFS= read -r l; do
  [[ "$l" == *" ||| "*" ||| "*" ||| "* ]] || continue
  raw=$((raw + 1))
  l=$(printf '%s' "$l" | sed -E 's/^[[:space:]]*([-*]|[0-9]+[.)])[[:space:]]+//')
  said=$(clean "${l%% ||| *}"); r=${l#* ||| }
  f=$(printf '%s' "${r%% ||| *}" | tr -d ' `*"'); r=${r#* ||| }
  says=$(clean "${r%% ||| *}"); why=$(clean "${r#* ||| }")
  # A quote of a few words matches somewhere by chance, so each side has to be at least a phrase long.
  [ -f "$w/file-$f" ] && [ "${#said}" -ge 15 ] && [ "${#says}" -ge 15 ] || continue
  grep -qF -- "$said" "$w/said" && grep -qF -- "$says" "$w/file-$f" || continue
  # The model's reason is cut at 200 characters, so each finding stays a line or two.
  found+="- The chat said \"$said\"; $f says \"$says\" (${why:0:200})"$'\n'
  kept=$((kept + 1))
  # The user reads these before the agent's reply, so the warning stays at the three a model listed first.
  [ "$kept" -lt 3 ] || break
done <<<"$out"
[ -z "$found" ] || printf '%s' "$found" > "$st/health-$sid"
printf '%s\t%s\t%s\t%s\tfound %s\tkept %s\n' "$(date +%Y-%m-%d\ %H:%M)" "$binding" "$model" "$tokens" "$raw" "$kept" >> "$st/judge-log"
exit 0
