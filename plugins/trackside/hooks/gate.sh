#!/usr/bin/env bash
# PreToolUse (Agent|Task|Skill): on a track whose CONTEXT.md lists "Checks before review", a subagent briefed to review
# code in one of the listed repos starts only once the checkout it names has no uncommitted changes and the listed
# checks passed on its commit, so hours of reviews never run on code that wasn't ready for them. A listed skill is
# recorded on the commit of the checkout its arguments name. The record is .state/checks (scripts/common.sh).
input=$(cat)
. "$(dirname "$0")/lib.sh"
[ -n "$binding" ] || exit 0
cfg=$(review_checks "$keep/$binding/CONTEXT.md")
[ -n "$cfg" ] || exit 0
names=$(awk -F'\t' '$1 == "repo" { print $2 }' <<<"$cfg")
[ -n "$names" ] || exit 0

deny() { jq -n --arg r "$1" '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "deny", permissionDecisionReason: $r}}'; exit 0; }
# mentioned <text>: the listed repos the text names as a word, comma-separated.
mentioned() { while IFS= read -r n; do printf '%s\n' "$1" | grep -qiwF -- "$n" && printf '%s\n' "$n"; done <<<"$names" | paste -sd, - | sed 's/,/, /g'; }

if [ "$tool" = Skill ]; then
  s=$(field .tool_input.skill); want=""
  while IFS= read -r k; do
    [ -n "$k" ] && { [ "$s" = "$k" ] || [ "${s##*:}" = "$k" ]; } && want=$k
  done < <(awk -F'\t' '$1 == "skill" { print $2 }' <<<"$cfg")
  [ -n "$want" ] || exit 0
  args=$(field .tool_input.args)
  all=$(checkouts_in "$args"); cos=$(of_repos "$names" <<<"$all")
  if [ -z "$cos" ]; then
    # Arguments that name another repo's checkout are about that repo, whatever names they mention.
    [ -z "$all" ] || exit 0
    m=$(mentioned "$args")
    [ -z "$m" ] || deny "trackside: name the path of the $m checkout this $want run checks in its arguments, so the run is recorded for that commit and the review that follows can start."
    exit 0
  fi
  note=""
  while IFS=$'\t' read -r top name; do
    if [ -n "$(repo_status "$top")" ]; then
      note="$note $name ($top) has uncommitted changes, so this run isn't recorded for its commit; a review of $name waits for a $want run on a committed checkout."
    else
      ledger_add "$keep" "$top" "skill:$want"
    fi
  done <<<"$cos"
  [ -z "$note" ] || jq -n --arg c "trackside:$note" '{hookSpecificOutput: {hookEventName: "PreToolUse", additionalContext: $c}}'
  exit 0
fi

case "$tool" in Agent|Task) ;; *) exit 0 ;; esac
brief=$(field .tool_input.prompt)
# A brief is a code review when it says review and names a pull request, a diff, a branch, a commit or a head.
lc=$(printf '%s' "$brief" | tr '[:upper:]' '[:lower:]')
re_review='(^|[^a-z])review'
re_code='pull request|(^|[^a-z])(pr|diff|branch|commit|head)([^a-z]|$)|#[0-9]'
[[ "$lc" =~ $re_review ]] && [[ "$lc" =~ $re_code ]] || exit 0
all=$(checkouts_in "$brief"); cos=$(of_repos "$names" <<<"$all")
if [ -z "$cos" ]; then
  [ -z "$all" ] || exit 0
  m=$(mentioned "$brief")
  [ -z "$m" ] || deny "trackside: this review names $m but not the path of the checkout the reviewer reads. Name it in the brief, so trackside can check the commit it reviews."
  exit 0
fi

scripts="$(cd "$(dirname "$0")/../scripts" && pwd)"
# 7 to 40 hex digits: git's shortest default abbreviation of a commit, up to its full id.
named=$(printf '%s\n' "$brief" | grep -oiwE '[0-9a-f]{7,40}' | tr '[:upper:]' '[:lower:]' | awk '!seen[$0]++')
todo=""
while IFS=$'\t' read -r top name; do
  head=$(git -C "$top" rev-parse HEAD 2>/dev/null) || continue
  items=""
  [ -z "$(repo_status "$top")" ] || items="$items
  - It has uncommitted changes, and the reviewer reads the files on disk: commit them first."
  # The brief may also name other commits, such as the base, so it only has to name this one among them.
  seen="" match=""
  while IFS= read -r h; do
    [ -n "$h" ] || continue
    full=$(git -C "$top" rev-parse -q --verify "$h^{commit}" 2>/dev/null) || continue
    seen=1; [ "$full" != "$head" ] || match=1
  done <<<"$named"
  [ -z "$seen" ] || [ -n "$match" ] || items="$items
  - The brief names a commit of $name, but the checkout is at ${head:0:7}: brief the commit the checkout has, or check that one out."
  cmd=$(awk -F'\t' -v n="$name" '$1 == "repo" && $2 == n { print $3; exit }' <<<"$cfg")
  [ -z "$cmd" ] || check_passed "$keep" "$top" tests || items="$items
  - Its tests haven't passed on this commit. Run them with: bash \"$scripts/checks.sh\" \"$proj\" \"$binding\" run \"$top\" (it runs \`$cmd\`; it can take a while, so it can run in the background)."
  while IFS= read -r k; do
    [ -n "$k" ] || continue
    check_passed "$keep" "$top" "skill:$k" || items="$items
  - $k hasn't run on this branch yet. Run it first, with \"$top\" in its arguments, and fix what it finds."
  done < <(awk -F'\t' '$1 == "skill" { print $2 }' <<<"$cfg")
  [ -z "$items" ] || todo="$todo
- $name, $top at ${head:0:7}:$items"
done <<<"$cos"
[ -z "$todo" ] && exit 0
deny "trackside: this review can't start yet. The track's Checks before review (in $(rel "$keep/$binding")/CONTEXT.md) aren't met for the code it reviews:$todo
Start the review once they are. Tests count on the commit they ran on, and the skills on any earlier commit of the same branch, so a fix after this needs only its tests again."
