# Shared setup for the trackside hooks. Sourced, not run.
# Every hook fails open: without jq, a trackside folder or a session id, it exits 0 and changes nothing,
# so trackside never breaks a session. The Claude Code process the judge starts (hooks/judge.sh) runs none of them.
set -uo pipefail
[ -z "${TRACKSIDE_CHILD:-}" ] || exit 0
command -v jq >/dev/null 2>&1 || exit 0
. "$(dirname "${BASH_SOURCE[0]}")/../scripts/common.sh"

# A hook that already read its input, to decide early whether to run, passes it on in $input.
[ -n "${input+x}" ] || input=$(cat)
field() { jq -r "$1 // \"\"" <<<"$input" 2>/dev/null; }
# The fields the hooks use, in one jq call: each hook runs often, and every jq call costs about as much as the rest of
# a quick hook together.
sid="" cwd="" src="" stitle="" prompt="" transcript="" event="" tool="" cmd="" file="" agent="" reason="" trigger="" stop_active=""
eval "$(jq -r '@sh "sid=\(.session_id // "") cwd=\(.cwd // "") src=\(.source // "") stitle=\(.session_title // "") prompt=\(.prompt // "") transcript=\(.transcript_path // "") event=\(.hook_event_name // "") tool=\(.tool_name // "") cmd=\(.tool_input.command // "") file=\(.tool_input.file_path // .tool_input.notebook_path // "") agent=\(.tool_input.subagent_type // "") reason=\(.reason // "") trigger=\(.trigger // "") stop_active=\(.stop_hook_active // false)"' <<<"$input" 2>/dev/null)" || exit 0
proj=$(canon "${CLAUDE_PROJECT_DIR:-$PWD}")
root=$(keep_root "$proj" "$cwd")
keep=$(keep_dir "$root")
[ -d "$keep" ] || exit 0
st="$keep/.state"
if [ ! -d "$st" ]; then
  mkdir -p "$st" || exit 0
  printf '*\n' > "$st/.gitignore"
fi

[[ "${sid:-}" =~ ^[A-Za-z0-9._-]+$ ]] || exit 0
# The Claude Code process of this session: hooks were seen (Claude Code 2.1, 2026-11) to run as its direct children;
# hooks.json starts each with exec, so no shell stays in between. In Git Bash the parent of a hook is always 1, but Claude
# Code was seen (2.1.358, 2026-12, on Windows) to give hooks its Windows process id in CLAUDE_PID. Without that, it's
# empty, and a chat is recognized only by its session and title.
claude_pid=$PPID
if [ -n "$on_windows" ]; then
  claude_pid="${CLAUDE_PID:-}"
  [[ "$claude_pid" =~ ^[0-9]+$ ]] || claude_pid=""
fi
# The chat's track, or nothing when it isn't on one; unbound is 1 when the user unbound it.
binding=$(binding_of "$keep" "$sid")
unbound=""
[ "$binding" != off ] || { binding=""; unbound=1; }
# In a Claude Code worktree session, CLAUDE_PROJECT_DIR stays at the main checkout and cwd is the worktree. SessionStart
# records it in wt-<session>, so a chat that later cd's into a worktree, say to run its tests, stays what it started as.
if [ -f "$st/wt-$sid" ]; then
  worktree=$(cat "$st/wt-$sid")
else
  worktree=$(worktree_root "$root" "$(canon "${cwd:-$proj}")")
fi
