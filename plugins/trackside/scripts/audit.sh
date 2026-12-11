#!/usr/bin/env bash
# Usage: audit.sh <project root> <feature>/<track> start|save|due|reviewed
# trackside's automatic check of one track. start prints the open issues a chat can fix itself, and the ones that need
# the user only until they've been raised once (audit-<track>.raised), so the same question doesn't come back at every
# start in every chat; save prints only the ones not reported yet. Both skip the scan when the track's files haven't
# changed since the last one, so a clean or unchanged track costs almost nothing. due prints "due" when the track needs
# a deep review (the audit skill) and marks one as started; reviewed records that its result was handled.
set -uo pipefail
. "$(dirname "$0")/common.sh"
proj=$(canon "${1:?project root}")
root=$(keep_root "$proj" "$PWD")
track="${2:?<feature>/<track>}"
mode="${3:?start, save, due or reviewed}"
case "$mode" in start|save|due|reviewed) ;; *) echo "Unknown mode: $mode. Use start, save, due or reviewed." >&2; exit 1 ;; esac
keep=$(keep_dir "$root")
f="${track%%/*}"
t="${track#*/}"
valid_name "$f" && valid_name "$t" && [ -f "$keep/$track/STATE.md" ] || exit 0
st="$keep/.state"
mkdir -p "$st"
[ -f "$st/.gitignore" ] || printf '*\n' > "$st/.gitignore"
feature="$keep/$f/FEATURE.md"
context="$keep/$track/CONTEXT.md"
state="$keep/$track/STATE.md"
notes="$keep/$track/NOTES.md"
lessons="$keep/$track/LESSONS.md"
cache="$st/audit-$f@$t"
told="$cache.told"
raised="$cache.raised"
# The issues only the user can settle. The others a chat fixes itself, so every chat is told about them.
ask_keys="inbox-stale lessons-stale acceptance big-read"

size() { if [ -f "$1" ]; then wc -c < "$1" | tr -d ' '; else echo 0; fi; }
# content_fingerprint: the track's files and the feature's source docs. The deep review compares it across weeks, so
# it leaves out the date and the script.
content_fingerprint() {
  { cat "$feature" "$context" "$state" "$notes" "$lessons" 2>/dev/null
    source_docs "$keep" "$f" | while IFS= read -r p; do cat "$root/$p"; done; } | cksum | tr ' ' '-'
}
# The quick check's cache adds the script and the date: a trackside update with different checks scans again, and
# so does a new day, since the Inbox check depends on the date.
fingerprint() { { date +%Y-%m-%d; cat "$0"; content_fingerprint; } | cksum | tr ' ' '-'; }
epoch() { date -j -f %Y-%m-%d "$1" +%s 2>/dev/null || date -d "$1" +%s 2>/dev/null; }

# fits <reload part> <file> <key> <how to fix>: flags the file when that part of the reload would leave some of it out.
# Fixes aim about 1,000 bytes under, so a file doesn't flip back every save.
fits() {
  local r left short big
  r=$(rel "$2")
  case "$1" in *"Read $r for them."*|*"Read $r for the rest of it."*|*"read $r for the rest."*|*"read $r in full."*) ;; *) return 0 ;; esac
  left=$(printf '%s\n' "$1" | awk -v r="$r" 'index($0, "[Not loaded, to stay under the hook output limit: ") == 1 && index($0, ". Read " r " for them.]") {
    sub(/^\[Not loaded, to stay under the hook output limit: /, ""); print substr($0, 1, length($0) - length(". Read " r " for them.]")) }')
  short=$(printf '%s\n' "$1" | awk -v r="$r" 'index($0, "[Cut short to stay under the hook output limit: ") == 1 && index($0, ". Read " r " for the rest of it.]") {
    sub(/^\[Cut short to stay under the hook output limit: /, ""); print substr($0, 1, length($0) - length(". Read " r " for the rest of it.]")) }' | paste -sd, - | sed 's/,/, /g')
  big=$(LC_ALL=C awk '/^(```|~~~)/ { fence = !fence }
    !fence && /^## / { name = substr($0, 4); sub(/[[:space:]]+$/, "", name); if (name == "") name = "-" }
    name != "" { size[name] += length($0) + 1 }
    END { for (k in size) if (size[k] > max) { max = size[k]; top = k }; if (top != "") printf "%s (%d bytes)", top, max }' "$2" 2>/dev/null)
  printf '%s\t%s is %s bytes, more than the reload loads whole%s%s%s: %s until it is about 1,000 bytes smaller.\n' \
    "$3" "${2##*/}" "$(size "$2")" "${left:+ (it would leave out $left)}" "${short:+ (it would cut $short short)}" \
    "${big:+; its largest section is $big}" "$4"
}

checks() {
  local s n missing big p path day now docs defined gone part
  # The reload has no fixed size limits: STATE.md, with LESSONS.md on a clean track, gets a hook output of its own,
  # and FEATURE.md and CONTEXT.md share the other with trackside's rules and the repos' report, which gives way to them.
  part=$(reload_state "$keep" "$track")
  fits "$part" "$state" state-fit "move older lines of its largest sections to NOTES.md, such as the oldest Done-log lines, settled Gotchas and handled Inbox lines"
  [ ! -f "$lessons" ] || fits "$part" "$lessons" lessons-fit "merge or replace lessons rather than adding more"
  part=$(reload_files "$keep" "$track" "$(files_room "$keep" "$track")")
  fits "$part" "$feature" feature-fit "move detail into the tracks or a source doc"
  fits "$part" "$context" context-fit "move reference lists to NOTES.md"
  [ -n "$(section_line "$state" "Next step")" ] || printf 'next-step\tNext step is empty: write one concrete action (the file and function to touch, or the command to run).\n'
  n=$(section "$state" Current | grep -E '^[[:space:]]*[-*] ' | grep -v 'Ticket: none' | grep -vE ':[[:space:]]*$' | grep -cvE '\[(verified|assumed)\]')
  [ "$n" -gt 0 ] && printf 'unmarked\t%s Current line(s) are not marked [verified] or [assumed].\n' "$n"
  n=$(grep -E '^[[:space:]]*- \[ \] ' "$state" | grep -civ 'acceptance')
  [ "$n" -gt 0 ] && printf 'acceptance\t%s open ticket(s) in STATE.md have no acceptance check.\n' "$n"
  n=$(cat "$feature" "$context" "$state" 2>/dev/null | grep -v '<!--' | grep -cE "<[a-z][a-z ,:/.()'-]{12,}>")
  [ "$n" -gt 0 ] && printf 'placeholder\t%s template placeholder line(s) are left in FEATURE.md, CONTEXT.md or STATE.md: fill them in or delete them.\n' "$n"
  missing=""
  big=""
  while IFS=$'\t' read -r p sect base kind; do
    [ -n "$p" ] || continue
    # Only real paths and trackside's own files count: lists also name subagents and files inside a listed folder.
    case "$p" in *'<'*|*'*'*|*' '*|*DIGEST.md) continue ;; esac
    if [[ "$p" == */* ]]; then
      path="$root/$p"
    else
      case "$p" in NOTES.md|CONTEXT.md|STATE.md|FEATURE.md|DECISIONS.md) path="$base/$p" ;; *) continue ;; esac
    fi
    if [ ! -e "$path" ]; then
      missing="${missing:+$missing, }$p"
    elif [ "$kind" = start ] && [ -f "$path" ]; then
      # An entry that names a section, such as "`NOTES.md` § Summary", loads only that section.
      if [ "$sect" = - ]; then
        n=$(size "$path")
      elif ! n=$(section_named "$path" "$sect" | wc -c | tr -d ' '); then
        missing="${missing:+$missing, }$p § $sect"
        continue
      fi
      # 15 KB is more than the reload's whole budget for one file, so a file that size costs more at every start than
      # the track's own files.
      label="$p"
      [ "$sect" = - ] || label="$p § $sect"
      [ "$n" -le 15360 ] || big="${big:+$big, }$label ($(( n / 1024 )) KB)"
    fi
  done < <(
    listed_at "$feature" "Source docs" "$keep/$f" source
    listed_at "$feature" "Read on start" "$keep/$f" start
    listed_at "$context" "Read on start" "$keep/$track" start
  )
  [ -n "$missing" ] && printf 'missing-path\tFEATURE.md or CONTEXT.md names files or sections that do not exist: %s.\n' "$missing"
  [ -n "$big" ] && printf 'big-read\tRead at every start but large: %s. The deep review can propose a short summary to load instead.\n' "$big"
  if [ -f "$notes" ]; then
    n=$(awk 'NR == FNR { if (length($0) >= 40) seen[$0] = 1; next } length($0) >= 40 && !/^#/ && !/<!--/ && ($0 in seen)' "$notes" "$state" | wc -l | tr -d ' ')
    [ "$n" -gt 0 ] && printf 'duplicate\t%s line(s) appear word for word in both STATE.md and NOTES.md: keep them in NOTES.md only.\n' "$n"
  fi
  # A cited ID counts as gone only when the docs define IDs like it and none of them mentions it, so ticket
  # keys and other IDs from outside the docs aren't flagged.
  docs=$(source_docs "$keep" "$f" | while IFS= read -r p; do printf '%s/%s\n' "$root" "$p"; done)
  if [ -n "$docs" ]; then
    defined=$(printf '%s\n' "$docs" | while IFS= read -r p; do cat "$p"; done \
      | awk '(/^\|[ \t]*\**[A-Z]+-[0-9]+/ || /^#+[ \t]/) && match($0, /[A-Z]+-[0-9]+/) { s = substr($0, RSTART, RLENGTH); sub(/-.*/, "", s); print s }' | sort -u | tr '\n' ' ')
    # The first ten are enough to start rechecking, and keep the start message short.
    gone=$(comm -23 <(ids_in "$state" "$context" | awk -v p=" $defined" '{ s = $0; sub(/-.*/, "", s); if (index(p, " " s " ")) print }') \
      <(printf '%s\n' "$docs" | while IFS= read -r p; do ids_in "$p"; done | sort -u) | head -10 | paste -sd ',' - | sed 's/,/, /g')
    [ -n "$gone" ] && printf 'id-missing\tSTATE.md or CONTEXT.md cites IDs no source doc mentions: %s. Check each with the trackside lookup skill: fix the line if the docs renamed or removed it, or ask the user whether to record it in the docs if it is new.\n' "$gone"
  fi
  # An Inbox line hands work to this track, which takes it up within days, so one left for two weeks has most likely
  # been forgotten. A line the user put off until a date, marked "until YYYY-MM-DD", waits until then.
  now=$(date +%s)
  n=0
  while IFS= read -r line; do
    day=$(printf '%s' "$line" | grep -oE '^[[:space:]]*[-*] [0-9]{4}-[0-9]{2}-[0-9]{2}' | grep -oE '[0-9]{4}-[0-9]{2}-[0-9]{2}') || continue
    s=$(epoch "$day") || continue
    [ -n "$s" ] && [ $(( (now - s) / 86400 )) -gt 14 ] || continue
    u=$(printf '%s' "$line" | grep -oE 'until [0-9]{4}-[0-9]{2}-[0-9]{2}' | grep -oE '[0-9-]{10}' | tail -1)
    [ -z "$u" ] || { u=$(epoch "$u") && [ -n "$u" ] && [ "$u" -gt "$now" ] && continue; }
    n=$((n + 1))
  done < <(section "$state" Inbox | grep -v '<!--')
  [ "$n" -gt 0 ] && printf 'inbox-stale\t%s Inbox item(s) are older than two weeks: ask the user how to handle them, or until when to put them off.\n' "$n"
  starts_clean "$keep" "$track" || return 0
  if [ ! -f "$lessons" ]; then
    printf 'lessons-missing\tEach item on this track starts clean, but it has no LESSONS.md: create it from %s.\n' "$(canon "$ts_scripts/../templates/LESSONS.md")"
    return 0
  fi
  # stale_lines <section> <days>: how many lines in that section of LESSONS.md have no date, or a last date
  # older than <days>.
  stale_lines() {
    local line day c=0
    while IFS= read -r line; do
      day=$(printf '%s' "$line" | grep -oE '[0-9]{4}-[0-9]{2}-[0-9]{2}' | tail -1)
      s=""
      [ -n "$day" ] && s=$(epoch "$day")
      if [ -z "$s" ] || [ $(( (now - s) / 86400 )) -gt "$2" ]; then c=$((c + 1)); fi
    done < <(section "$lessons" "$1" | grep -E '^[[:space:]]*[-*] ')
    echo "$c"
  }
  # A lesson is meant to hold while a track lasts; one nobody confirmed in a quarter may no longer be true. A candidate
  # becomes a lesson when it comes up again, and two months without that means it was a one-off.
  n=$(stale_lines Lessons 90)
  [ "$n" -gt 0 ] && printf 'lessons-stale\t%s lesson(s) in LESSONS.md were not confirmed in the last 90 days: ask the user whether to keep, edit or drop each.\n' "$n"
  n=$(stale_lines Candidates 60)
  [ "$n" -gt 0 ] && printf 'candidates-old\t%s candidate lesson(s) in LESSONS.md did not come up again in 60 days: move them to NOTES.md.\n' "$n"
  return 0
}

if [ "$mode" = due ] || [ "$mode" = reviewed ]; then
  deep="$st/deep-$f@$t"
  now=$(date +%s)
  ns=$(size "$notes")
  fp=$(content_fingerprint)
  if [ "$mode" = reviewed ]; then
    printf '%s %s %s\n' "$now" "$ns" "$fp" > "$deep"
    rm -f "$deep.started"
    exit 0
  fi
  # A deep review is due when the notes grew by 10 KB, about a page of new notes, since the last one, or two weeks
  # passed with changes, but at most once every TRACKSIDE_REVIEW_DAYS days (default 7; 0 turns automatic reviews off):
  # on a busy track the notes grow 10 KB in a day or two, and daily reviews handed the user about ten items each time,
  # while what a review catches builds up over days. It's recorded only once its result is handled, so a result lost to
  # /clear is retried. A review takes minutes, so one started in the last hour is still running, and one older than that
  # was lost.
  days="${TRACKSIDE_REVIEW_DAYS:-7}"
  [[ "$days" =~ ^[0-9]+$ ]] || days=7
  [ "$days" != 0 ] || exit 0
  [ -n "$(find "$deep.started" -mmin -60 2>/dev/null)" ] && exit 0
  if [ -f "$deep" ]; then
    read -r last lsize lfp < "$deep"
    [ $(( now - ${last:-0} )) -ge $(( days * 86400 )) ] || exit 0
    [ $(( ns - ${lsize:-0} )) -ge 10240 ] || { [ $(( now - ${last:-0} )) -ge 1209600 ] && [ "$fp" != "$lfp" ]; } || exit 0
  elif [ "$ns" -lt 10240 ]; then
    printf '%s %s %s\n' "$now" "$ns" "$fp" > "$deep"
    exit 0
  fi
  touch "$deep.started"
  echo due
  exit 0
fi

fp=$(fingerprint)
if [ -f "$cache" ] && [ "$(head -1 "$cache")" = "$fp" ]; then
  [ "$mode" = save ] && exit 0
  issues=$(tail -n +2 "$cache")
else
  issues=$(checks)
  tmp=$(mktemp "$(state_tmp "$keep")/audit.XXXXXX") || exit 0
  { printf '%s\n' "$fp"; [ -z "$issues" ] || printf '%s\n' "$issues"; } > "$tmp" && mv "$tmp" "$cache"
fi
if [ -z "$issues" ]; then
  rm -f "${told:?}" "${raised:?}"
  exit 0
fi
printed=""
while IFS=$'\t' read -r key msg; do
  if [ "$mode" = save ]; then
    grep -qx "$key" "$told" 2>/dev/null && continue
  elif [[ " $ask_keys " == *" $key "* ]]; then
    grep -qxF -- "$key"$'\t'"$msg" "$raised" 2>/dev/null && continue
  fi
  printf -- '- %s\n' "$msg"
  printed+="$key"$'\t'"$msg"$'\n'
done <<< "$issues"
printf '%s\n' "$issues" | cut -f1 > "$told"
# An issue that needs the user counts as raised once it was printed, until its text changes; one that's gone is dropped,
# so it's raised again if it comes back.
tmp=$(mktemp "$(state_tmp "$keep")/raised.XXXXXX") || exit 0
{ cat "$raised" 2>/dev/null; printf '%s' "$printed"; } | grep -xF -f <(printf '%s\n' "$issues") \
  | grep -E "^($(printf '%s' "$ask_keys" | tr ' ' '|'))"$'\t' | sort -u > "$tmp"
mv "$tmp" "$raised"
