#!/usr/bin/env bash
# rename.sh <project root> <feature>[/<track>] <new name>: rename a track within its feature, or a whole
# feature. Every reference to it inside the trackside folder is updated, chats bound to it stay bound (those named
# after it get the new name at their next message), its git stamps and review record follow it, and the index
# is refreshed.
set -uo pipefail
. "$(dirname "$0")/common.sh"
proj=$(canon "${1:?project root}")
root=$(keep_root "$proj" "$PWD")
target="${2:?<feature> or <feature>/<track>}"
new="${3:?new name}"
keep=$(keep_dir "$root")
st="$keep/.state"

feature="${target%%/*}"
track=""
[[ "$target" == */* ]] && track="${target#*/}"
valid_name "$feature" || { echo "Not a feature name: $feature" >&2; exit 1; }
if [ -n "$track" ] && ! valid_name "$track"; then echo "Not a track name: $track" >&2; exit 1; fi
valid_name "$new" || { echo "Not a valid name: $new. Use letters, digits, '.', '_' and '-', starting with a letter or digit." >&2; exit 1; }
if [ -n "$track" ]; then
  [ "$new" != off ] || { echo "A track can't be named off: /trackside:start off unbinds a chat." >&2; exit 1; }
  old="$feature/$track"
  to="$feature/$new"
  [ -f "$keep/$old/STATE.md" ] || { echo "No track $old." >&2; exit 1; }
else
  old="$feature"
  to="$new"
  [ -d "$keep/$old" ] || { echo "No feature $old." >&2; exit 1; }
fi
[ ! -e "$keep/$to" ] || { echo "$(rel "$keep/$to") already exists." >&2; exit 1; }

mv "$keep/$old" "$keep/$to" || exit 1
echo "Renamed $(rel "$keep/$old") to $(rel "$keep/$to")"

# References are full names (<feature>/<track>) and .trackside/ paths; a feature's bare name is too often a plain
# word to replace, except in the headers trackside's templates write.
re_() { printf '%s' "${1//./\\.}"; }
args=(-e "s,\\.trackside/$(re_ "$old")(/|[^A-Za-z0-9._-]|$),.trackside/$to\\1,g")
if [ -n "$track" ]; then
  args+=(-e "s,(^|[^A-Za-z0-9._/-])$(re_ "$old")(/|[^A-Za-z0-9._-]|$),\\1$to\\2,g")
else
  args+=(-e "s,^(# (Feature|Decisions): )$(re_ "$old")([^A-Za-z0-9._-]|$),\\1$to\\3,")
  for t in $(list_tracks "$keep" "$to"); do
    args+=(-e "s,(^|[^A-Za-z0-9._/-])$(re_ "$old/$t")(/|[^A-Za-z0-9._-]|$),\\1$to/$t\\2,g")
  done
fi
updated=0
while IFS= read -r f; do
  f="$keep/${f#./}"
  # Twice: a match takes the character after it, so a name one character after another is seen only on a second
  # pass.
  tmp=$(mktemp "$(state_tmp "$keep")/rename.XXXXXX") || continue
  sed -E "${args[@]}" "${args[@]}" "$f" > "$tmp" || { rm -f "$tmp"; continue; }
  if cmp -s "$f" "$tmp"; then rm -f "$tmp"; else replace_with "$tmp" "$f"; updated=$((updated + 1)); fi
done < <(cd "$keep" && find . -name '*.md' -not -path './.git/*' -not -path './.state/*' -not -path './_archive/*' -not -name INDEX.md)
echo "Files updated to the new name: $updated"

# The new name of a full name that the rename touches, or nothing.
renamed_to() {
  if [ -n "$track" ]; then
    [ "$1" != "$old" ] || printf '%s' "$to"
  else
    [[ "$1" != "$old"/* ]] || printf '%s' "$to/${1#*/}"
  fi
}
kept=0
renamed=0
for b in "$st"/track-*; do
  [ -f "$b" ] || continue
  v=$(cat "$b")
  nv=$(renamed_to "$v")
  [ -n "$nv" ] || continue
  sid="${b##*/track-}"
  printf '%s\n' "$nv" > "$b"
  kept=$((kept + 1))
  # The chat's agent still has the old paths, so it's told at its next message.
  printf 'trackside: this chat'"'"'s track was renamed from %s to %s.\t%s was renamed to %s; its files are now in %s/. Use that path from now on.\n' \
    "$v" "$nv" "$v" "$nv" "$(rel "$keep/$nv")" > "$st/notice-$sid"
  # The Inbox lines it has seen are rewritten like the track's files, so they don't come back to it as new.
  if [ -f "$st/inbox-$sid" ] && tmp=$(mktemp "$(state_tmp "$keep")/inbox.XXXXXX"); then
    sed -E "${args[@]}" "${args[@]}" "$st/inbox-$sid" > "$tmp" && mv "$tmp" "$st/inbox-$sid" || rm -f "$tmp"
  fi
  # What the chat was offered follows the new name too, so a later move to another track still sees the name it took.
  [ "$(cat "$st/name-asked-$sid" 2>/dev/null)" != "$v" ] || printf '%s\n' "$nv" > "$st/name-asked-$sid"
  cur=$(cat "$st/rename-$sid" 2>/dev/null)
  case "$cur" in "$v") printf '%s\n' "$nv" > "$st/rename-$sid" ;; "$v · "[0-9]*) printf '%s\n' "$nv${cur#"$v"}" > "$st/rename-$sid" ;; esac
  # Only a title that is the old track's name, numbered or not, follows it; a chat with any other title, or none, keeps
  # it. Only a hook can rename a chat, so the bind hook applies this at the chat's next message, and says so.
  cur=$(cat "$st/seen-$sid" 2>/dev/null)
  case "$cur" in "$v") t="$nv" ;; "$v · "[0-9]*) t="$nv${cur#"$v"}" ;; *) continue ;; esac
  printf '%s' "$t" > "$st/title-$sid"
  renamed=$((renamed + 1))
done
echo "Chats kept bound: $kept, renamed at their next message: $renamed"
tab=$'\t'
for m in "$st"/named-* "$st"/host-*; do
  [ -f "$m" ] || continue
  # A desktop link keeps its holder after the track's name.
  v=$(cut -f1 "$m")
  rest=$(cut -s -f2- "$m")
  nv=$(renamed_to "$v")
  [ -z "$nv" ] || printf '%s%s\n' "$nv" "${rest:+$tab$rest}" > "$m"
done

# The records trackside keeps for each track move too, so a renamed track isn't reviewed or checked again just for its
# new name, and its unsaved-work note stays with it.
if [ -n "$track" ]; then pairs="$old $to"; else pairs=$(list_tracks "$keep" "$to" | awk -v o="$old" -v n="$to" '{ print o "/" $0, n "/" $0 }'); fi
while read -r from into; do
  [ -n "$from" ] || continue
  fk="${from%%/*}@${from#*/}"
  nk="${into%%/*}@${into#*/}"
  track_records "$keep" "$from" | while IFS= read -r r; do mv "$st/$r" "$st/${r%%-*}-$nk${r#*-"$fk"}"; done
done <<< "$pairs"

bash "$ts_scripts/index.sh" "$root"
commit_keep "$keep" "Rename $old to $to"
exit 0
