#!/usr/bin/env bash
# Usage: bind.sh <project root> <session id> <name | off> [move]
# Binds a chat from the start skill, which a typed /trackside:start also runs, or unbinds it with "off". With "move",
# from the save skill, a chat with unsaved work switches anyway and takes that work along. After binding it prints what
# trackside tells every chat that gets onto a track (reload_head), and when the chat moves to a track it wasn't offered
# before (offer_name), the offer of the track's name for the agent to pass on.
set -uo pipefail
. "$(dirname "$0")/common.sh"
proj=$(canon "${1:?project root}")
root=$(keep_root "$proj" "$PWD")
sid="${2:-}"
name="${3:-}"
keep=$(keep_dir "$root")
st="$keep/.state"
[[ "$sid" =~ ^[A-Za-z0-9._-]+$ ]] || { echo "No valid session id: $sid" >&2; exit 1; }
[ -d "$keep" ] || { echo "No trackside folder at $keep" >&2; exit 1; }
mkdir -p "$st"
[ -f "$st/.gitignore" ] || printf '*\n' > "$st/.gitignore"
if [ -f "$st/wt-$sid" ]; then worktree=$(cat "$st/wt-$sid"); else worktree=$(worktree_root "$root" "$(canon "$PWD")"); fi

# The hooks need jq and do nothing without it, so binding would look like it worked when nothing reloads or
# reminds.
note_jq() {
  command -v jq >/dev/null 2>&1 || echo "Note: jq isn't installed, so trackside's hooks are off: no reload after /clear or a compaction, and no save reminders. Install jq to turn them on."
}

if [ "$name" = off ]; then
  unsaved=""
  [ -f "$st/dirty-$sid" ] && unsaved=" Its work since the last save wasn't saved there."
  was=$(unbind_chat "$keep" "$sid")
  if [ -z "$was" ]; then
    echo "This chat isn't bound to a track, and trackside won't bind it on its own."
  else
    echo "Unbound this chat from $was.$unsaved"
  fi
  note_jq
  exit 0
fi

before=$(binding_of "$keep" "$sid")
target=$(bind_chat "$keep" "$sid" "$name" "${4:-}")
case $? in
  1) echo "No track is named \"$name\". Use a track's full name, <feature>/<track>." >&2; exit 1 ;;
  2) echo "This chat has unsaved work on $target. Save it there first with /trackside:save, or unbind with /trackside:start off if it doesn't belong there, then bind again." >&2; exit 2 ;;
esac
offered=""
offer_name "$keep" "$sid" "$before" "$target" && offered=1
inbox_seen "$keep" "$sid" "$target"
# A track the start skill just created is listed only once the index is regenerated.
bash "$ts_scripts/index.sh" "$root" >/dev/null 2>&1
echo "Bound this chat to $target."
# The prompt hook can show an offer only at the next prompt, after the reply, beside the user's answer to something
# else, so the agent makes it in the line that says the chat is bound.
if [ -n "$offered" ]; then
  touch "$st/rename-shown-$sid"
  echo "Add to the line that tells the user the chat is bound, in these words: $(offer_line "$keep" "$sid") Don't rename the chat yourself."
fi
note_jq
echo
echo "What trackside tells every chat on this track:"
reload_head "$keep" "$sid" "$target" "$([ "${4:-}" = move ] && echo move || echo bind)" "$PWD"
