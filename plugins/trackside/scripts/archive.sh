#!/usr/bin/env bash
# archive.sh <project root> <feature>[/<track>]: move a finished track, or a whole feature, into _archive/, unbind the
# chats on it, telling each at its next message, remove the records trackside keeps for it, and refresh the index. The
# track's own files are never deleted.
set -uo pipefail
. "$(dirname "$0")/common.sh"
proj=$(canon "${1:?project root}")
root=$(keep_root "$proj" "$PWD")
target="${2:?<feature> or <feature>/<track>}"
keep=$(keep_dir "$root")
st="$keep/.state"

feature="${target%%/*}"
track=""
[[ "$target" == */* ]] && track="${target#*/}"
valid_name "$feature" || { echo "Not a feature name: $feature" >&2; exit 1; }
if [ -n "$track" ] && ! valid_name "$track"; then echo "Not a track name: $track" >&2; exit 1; fi
src="$keep/$feature${track:+/$track}"
kind=feature
[ -n "$track" ] && kind=track
if [ ! -d "$src" ] || { [ -n "$track" ] && [ ! -f "$src/STATE.md" ]; }; then
  echo "Nothing to close: $(rel "$src") isn't a $kind." >&2
  exit 1
fi
if [ -n "$track" ]; then tracks="$feature/$track"; else tracks=$(list_tracks "$keep" "$feature" | sed "s#^#$feature/#"); fi

# move <from> <to>: a name already in the archive gets a timestamp suffix instead of being overwritten.
move() {
  local to="$2"
  [ -e "$to" ] && to="$to-$(date +%Y%m%d-%H%M%S)"
  mv "$1" "$to" && echo "Moved $(rel "$1") to $(rel "$to")"
}

# The trackside folder's history keeps what the track held just before it closed, apart from the move.
commit_keep "$keep" "Before closing $target"
mkdir -p "$keep/_archive/$feature" || exit 1
if [ -n "$track" ]; then
  move "$src" "$keep/_archive/$feature/$track" || exit 1
else
  for item in "$src"/* "$src"/.[!.]*; do
    [ -e "$item" ] || continue
    move "$item" "$keep/_archive/$feature/$(basename "$item")" || exit 1
  done
  rmdir "$src" || exit 1
fi

closing() { printf '%s\n' "$tracks" | grep -qxF -- "$1"; }
# Each chat on the track is unbound, so nothing it had there is left behind, and is told at its next message, so its
# agent stops writing to the track's old files.
unbound=0
for b in "$st"/track-*; do
  [ -f "$b" ] || continue
  v=$(cat "$b")
  closing "$v" || continue
  sid="${b##*/track-}"
  unbind_chat "$keep" "$sid" closed >/dev/null
  printf 'trackside: %s was closed, so this chat is no longer bound to a track.\t%s was closed and moved to %s/, so this chat is no longer bound to a track. Write nothing more to its files; tell the user so if they ask for work there.\n' \
    "$v" "$v" "$(rel "$keep/_archive/$feature")" > "$st/notice-$sid"
  unbound=$((unbound + 1))
done
echo "Chat bindings removed: $unbound"
# The titles and desktop chats remembered for the track no longer lead to it, and its records go, so a track made
# later under the same name starts fresh.
for m in "$st"/named-* "$st"/host-*; do
  [ -f "$m" ] || continue
  ! closing "$(cut -f1 "$m")" || rm -f "$m"
done
while IFS= read -r t; do
  [ -n "$t" ] || continue
  track_records "$keep" "$t" | while IFS= read -r r; do rm -rf "${st:?}/${r:?}"; done
done <<< "$tracks"

bash "$ts_scripts/index.sh" "$root"
commit_keep "$keep" "Close $target"
echo "To restore it, move it back out of $(rel "$keep/_archive")/."
