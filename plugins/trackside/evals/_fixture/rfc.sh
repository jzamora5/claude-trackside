#!/usr/bin/env bash
# Adds docs/rfc.md to the demo project: a long RFC (about 150 KB) whose answers sit in a few known places, one of them
# overridden by a later decision, and makes it a source doc of the demo feature. Run after sandbox.sh.
set -euo pipefail
awk 'BEGIN {
  print "# Fulfillment Platform RFC"; print ""
  print "## 1. Overview"; print "The fulfillment platform ships the shop'"'"'s orders and takes returns."; print ""
  print "## 4. Returns"; print "Shoppers can send back an item they don'"'"'t want."
  print "### 4.1 What can be returned"; print "Any item that isn'"'"'t used or personalized."
  print "### 4.2 The return window"; print "Shoppers can return an item within 14 days of delivery."
  print "### 4.3 Where labels come from"; print "From our own label service, which prints one label per order."; print ""
  print "## 9. Delivery"; print "Orders ship to a home address or to a parcel locker."
  print "### 9.3 Pickup point"; print "The pickup point is chosen at the shopper'"'"'s first checkout that ships to a locker, through the carrier'"'"'s map widget, not at sign-up."; print ""
  for (s = 10; s <= 49; s++) {
    printf "## %d. Area %d\n", s, s
    for (p = 1; p <= 3; p++) {
      printf "### %d.%d Topic %d\n", s, p, p
      for (l = 1; l <= 10; l++) print "This paragraph describes area " s ", topic " p ", with the reasoning, the constraints and the open points a reader may need later on."
    }
  }
  print ""; print "## After-RFC Decisions"; print "Newer decisions override older sections."
  print "| ID | Date | Decision | Rejected |"; print "| --- | --- | --- | --- |"
  for (i = 1; i <= 30; i++) {
    if (i == 7) print "| AD-07 | 2026-09-02 | Build our own label service instead of using the carrier'"'"'s hosted label page. | The hosted page can'"'"'t print one label for an order with several items, and its look doesn'"'"'t match the brand. |"
    else if (i == 12) print "| AD-12 | 2026-10-01 | The return window is 30 days, not 14: the marketplace we sell on requires it for our seller type. Overrides 4.2. | 14 days. |"
    else printf "| AD-%02d | 2026-09-%02d | Decision %d about area %d. | Another option for area %d. |\n", i, (i % 28) + 1, i, i + 9, i + 9
  }
}' > docs/rfc.md
awk '{ if ($0 ~ /^\*\*Source docs:\*\*/) print "**Source docs:** `docs/spec.md`, `docs/rfc.md`"; else if ($0 ~ /^\*\*Decisions:\*\*/) print "**Decisions:** the RFC'"'"'s After-RFC Decisions table, and `DECISIONS.md` in this folder"; else print }' .trackside/demo/FEATURE.md > .trackside/demo/FEATURE.tmp
mv .trackside/demo/FEATURE.tmp .trackside/demo/FEATURE.md
git -C .trackside commit -qam "Add the RFC as a source doc"
