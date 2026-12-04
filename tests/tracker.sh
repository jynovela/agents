#!/usr/bin/env bash
# Proves .agents/flow/tracker.sh closes landed tickets, reopens reverted ones,
# changes nothing the second time, and lists drift, against a fake Linear API
# (tests/tracker-fake-linear.py). No network, no real Linear.
# Usage: tests/tracker.sh
# It works in a temporary folder and changes nothing in this repo.

set -uo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
fake_pid=""
trap '[ -n "$fake_pid" ] && kill "$fake_pid" 2>/dev/null; rm -rf "$tmp"' EXIT

fail=0
say_fail() { echo "FAIL: $*"; fail=1; }
ok() { echo "ok: $*"; }
G() { git -c user.name=test -c user.email=test@example.invalid "$@"; }

# --- the fake Linear ----------------------------------------------------------
state="$tmp/linear.json"
cat > "$state" <<'EOF'
{"DRI-1": {"state": "Todo"}, "DRI-2": {"state": "In Progress"}, "DRI-3": {"state": "In Progress"},
 "DRI-4": {"state": "Backlog"}, "DRI-5": {"state": "In Progress"}, "DRI-6": {"state": "Todo"},
 "DRI-7": {"state": "Canceled"}, "DRI-8": {"state": "Todo"}}
EOF
export FAKE_KEY="lin_api_test_$(date +%s)_secret"
python3 -I "$root/tests/tracker-fake-linear.py" "$state" "$tmp/port" &
fake_pid=$!
for _ in 1 2 3 4 5 6 7 8 9 10; do [ -s "$tmp/port" ] && break; sleep 0.3; done
[ -s "$tmp/port" ] || { echo "FAIL: the fake Linear didn't start."; exit 1; }
export LINEAR_API_URL="http://127.0.0.1:$(cat "$tmp/port")/graphql"
export NO_PROXY="127.0.0.1" no_proxy="127.0.0.1"
moves() { [ -f "$state.moves" ] && wc -l < "$state.moves" | tr -d ' ' || echo 0; }
st() { python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))[sys.argv[2]]["state"])' "$state" "$1"; }

# --- a project with a remote main --------------------------------------------
git init -q --bare -b main "$tmp/origin.git"
project="$tmp/project"
mkdir -p "$project"
git -C "$project" init -q -b main
echo "# Sample" > "$project/README.md"
"$root/install.sh" "$project" docs-agent > /dev/null 2>&1 || say_fail "install.sh failed."
cd "$project" || exit 1
G add -A && G commit -q -m "start"
git remote add origin "$tmp/origin.git"
git push -q -u origin main 2>/dev/null

[ -x .agents/flow/tracker.sh ] && ok "install.sh installs an executable .agents/flow/tracker.sh" \
  || say_fail "install.sh didn't install .agents/flow/tracker.sh as executable."

# Lands a branch the way dev/land.sh does: a --no-ff merge pushed to main.
land() {
  local branch="$1" msg="$2"
  G checkout -q -b "$branch" main
  echo "$branch" >> "work-$(echo "$branch" | tr '/' '-').txt"
  G add -A && G commit -q -m "work on $branch"
  G checkout -q main
  G merge -q --no-ff -m "$msg" "$branch"
  git push -q origin main 2>/dev/null
}

T=.agents/flow/tracker.sh

# 1. Off by default.
out="$(LINEAR_API_KEY="$FAKE_KEY" $T landed 2>&1)"; code=$?
[ "$code" -eq 0 ] && echo "$out" | grep -q '^TRACKER OFF' && [ "$(moves)" = 0 ] \
  && ok "off by default: prints TRACKER OFF, exits 0, calls nothing" \
  || say_fail "with no settings, tracker.sh should be off. Exit $code: $out"

# 2. On, but no ids pattern.
echo 'TRACKER=linear' > .agents/local/tracker.sh
out="$(LINEAR_API_KEY="$FAKE_KEY" $T landed 2>&1)"; code=$?
[ "$code" -eq 2 ] && echo "$out" | grep -q 'TRACKER_IDS is empty' \
  && ok "on without TRACKER_IDS: refuses with exit 2" \
  || say_fail "TRACKER=linear without TRACKER_IDS should refuse. Exit $code: $out"

printf '%s\n' 'TRACKER=linear' "TRACKER_IDS='DRI-[0-9]+'" > .agents/local/tracker.sh

# 3. No key.
out="$(env -u LINEAR_API_KEY $T landed 2>&1)"; code=$?
[ "$code" -eq 2 ] && echo "$out" | grep -q 'LINEAR_API_KEY is not set' \
  && ok "no LINEAR_API_KEY: refuses with exit 2" \
  || say_fail "a missing key should refuse. Exit $code: $out"

export LINEAR_API_KEY="$FAKE_KEY"
all=""

# 4. A land closes its ticket.
land ticket/dri-1 "Merge DRI-1: first ticket"
out="$($T landed HEAD 2>&1)"; code=$?; all="$all$out"
[ "$code" -eq 0 ] && echo "$out" | grep -q '^CLOSED: DRI-1 Todo -> Done' && [ "$(st DRI-1)" = Done ] \
  && ok "landed: moves DRI-1 from Todo to Done" \
  || say_fail "landed should close DRI-1. Exit $code: $out"

# 5. Twice changes nothing.
before="$(moves)"
out="$($T landed HEAD 2>&1)"; code=$?; all="$all$out"
[ "$code" -eq 0 ] && echo "$out" | grep -q '^ALREADY CLOSED: DRI-1 is Done' && [ "$(moves)" = "$before" ] \
  && ok "landed twice: ALREADY CLOSED, no second change" \
  || say_fail "a second landed should change nothing. Exit $code: $out"

# 6. Several ids, and an id that's only in a lower-case branch name.
land ticket/dri-2 "Merge DRI-2 and DRI-3: two tickets"
out="$($T landed 2>&1)"; all="$all$out"
echo "$out" | grep -q '^CLOSED: DRI-2' && echo "$out" | grep -q '^CLOSED: DRI-3' \
  && ok "a land of two tickets closes both" || say_fail "both DRI-2 and DRI-3 should close: $out"
land ticket/dri-4 "Merge ticket/dri-4"
out="$($T landed 2>&1)"; all="$all$out"
echo "$out" | grep -q '^CLOSED: DRI-4 Backlog -> Done' \
  && ok "an id in a lower-case branch name (Merge ticket/dri-4) counts" || say_fail "DRI-4 should close: $out"

# 7. Canceled stays canceled.
land ticket/dri-7 "Merge DRI-7: was canceled"
out="$($T landed 2>&1)"; all="$all$out"
echo "$out" | grep -q '^ALREADY CLOSED: DRI-7 is Canceled' && [ "$(st DRI-7)" = Canceled ] \
  && ok "a canceled ticket is left canceled" || say_fail "DRI-7 should stay Canceled: $out"

# 8. A commit that isn't on origin/main yet.
G checkout -q -b ticket/dri-8 main
echo x > x.txt && G add -A && G commit -q -m "Merge DRI-8: not pushed"
out="$($T landed HEAD 2>&1)"; code=$?
[ "$code" -eq 2 ] && echo "$out" | grep -q 'is not on origin/main yet' && [ "$(st DRI-8)" = Todo ] \
  && ok "a commit not on origin/main is refused" || say_fail "an unpushed commit should be refused. Exit $code: $out"
G checkout -q main

# 9. --dry-run changes nothing.
before="$(moves)"
land ticket/dri-6 "Merge DRI-6: dry"
out="$($T landed --dry-run 2>&1)"; all="$all$out"
echo "$out" | grep -q '^WOULD CLOSE: DRI-6' && [ "$(moves)" = "$before" ] && [ "$(st DRI-6)" = Todo ] \
  && ok "landed --dry-run changes nothing" || say_fail "--dry-run should change nothing: $out"

# 10. A ticket that landed while the setting was missed, a revert, a merge of
# main into a ticket branch, and a direct commit that names a ticket.
# The merge of main into the branch names DRI-8, as git does
# ("Merge remote-tracking branch 'origin/main' into ticket/dri-65"); it sits
# off main's first-parent line, so it isn't a land.
G checkout -q -b ticket/dri-5 main
echo 5 > five.txt && G add -A && G commit -q -m "work"
G checkout -q main
echo typo >> README.md && G commit -q -am "DRI-8: fix a typo"
G checkout -q ticket/dri-5
G merge -q --no-edit -m "Merge remote-tracking branch 'origin/main' into ticket/dri-8" main
G checkout -q main
G merge -q --no-ff -m "Merge DRI-5: missed" ticket/dri-5
G revert --no-edit -m 1 HEAD >/dev/null 2>&1 || say_fail "couldn't revert the DRI-5 land."
land ticket/dri-1b "Merge DRI-1: first ticket, part 2"
git push -q origin main 2>/dev/null
rev_sha="$(git log --first-parent --format='%h %s' main | grep 'Revert "Merge DRI-5' | cut -d' ' -f1)"
# DRI-5 is reverted while open: no drift. Revert DRI-1's first land too: it
# landed again later, so it stays landed.
out="$($T landed "$rev_sha" 2>&1)"; code=$?
[ "$code" -eq 0 ] && echo "$out" | grep -q '^NOTHING TO CLOSE: .*it is a revert' \
  && ok "landed on a revert commit closes nothing" || say_fail "a revert should close nothing. Exit $code: $out"

G revert --no-edit -m 1 HEAD >/dev/null 2>&1   # reverts "Merge DRI-1: ... part 2"
git push -q origin main 2>/dev/null
out="$($T reconcile 2>&1)"; code=$?; all="$all$out"
echo "$out" | grep -q '^DRIFT: DRI-1 reverted in .*Linear says Done' \
  && ok "reconcile: a reverted land whose issue is Done is drift" || say_fail "DRI-1 should be reverted drift: $out"
echo "$out" | grep -q '^DRIFT: DRI-6 landed in .*Linear says Todo' \
  && ok "reconcile: a landed ticket whose issue is open is drift" || say_fail "DRI-6 should be landed drift: $out"
echo "$out" | grep -q 'DRI-5' \
  && say_fail "DRI-5 was reverted while open, so it's not drift: $out" \
  || ok "reconcile: a reverted ticket that is open is not drift"
echo "$out" | grep -q 'DRI-8' \
  && say_fail "\"DRI-8: fix a typo\" isn't a land, and DRI-8's unpushed land isn't on main: $out" \
  || ok "reconcile: only land commits on origin/main count"
echo "$out" | grep -q 'DRI-7' && say_fail "canceled DRI-7 isn't drift: $out"
[ "$code" -eq 1 ] && echo "$out" | grep -q '^RESULT: 2 drift' \
  && ok "reconcile exits 1 with RESULT: 2 drift" || say_fail "reconcile should exit 1 with 2 drift. Exit $code: $out"
[ "$(moves)" = "$before" ] && ok "reconcile without --fix changes nothing" || say_fail "reconcile without --fix changed Linear."

# 11. --fix moves both, then nothing drifts and a second --fix changes nothing.
out="$($T reconcile --fix 2>&1)"; code=$?; all="$all$out"
[ "$code" -eq 0 ] && echo "$out" | grep -q '^REOPENED: DRI-1 .*Done -> Todo' && echo "$out" | grep -q '^CLOSED: DRI-6 .*Todo -> Done' \
  && ok "reconcile --fix reopens DRI-1 and closes DRI-6" || say_fail "--fix should move DRI-1 and DRI-6. Exit $code: $out"
before="$(moves)"
out="$($T reconcile 2>&1)"; code=$?; all="$all$out"
[ "$code" -eq 0 ] && echo "$out" | grep -q '^RESULT: 0 drift' \
  && ok "reconcile after --fix: RESULT: 0 drift, exit 0" || say_fail "no drift should be left. Exit $code: $out"
out="$($T reconcile --fix 2>&1)"; all="$all$out"
[ "$(moves)" = "$before" ] && echo "$out" | grep -q '^RESULT: 0 fixed' \
  && ok "a second --fix changes nothing" || say_fail "a second --fix should change nothing: $out"

# 12. A land of a ticket Linear doesn't have.
land ticket/dri-99 "Merge DRI-99: unknown"
out="$($T landed 2>&1)"; code=$?
[ "$code" -eq 1 ] && echo "$out" | grep -q '^WARN: DRI-99 is not in Linear' \
  && ok "a land of a ticket Linear doesn't have warns and exits 1" || say_fail "DRI-99 should warn. Exit $code: $out"

# 13. check and history.
out="$($T check 2>&1)"; code=$?
[ "$code" -eq 0 ] && echo "$out" | grep -q '^TRACKER READY' && ok "check: TRACKER READY" || say_fail "check should pass. Exit $code: $out"
mkdir -p dev && printf '#!/bin/sh\necho LANDED\n' > dev/land.sh
echo "TRACKER_LAND_SCRIPT='dev/land.sh'" >> .agents/local/tracker.sh
out="$($T check 2>&1)"; code=$?
[ "$code" -eq 2 ] && echo "$out" | grep -q "dev/land.sh doesn't call .agents/flow/tracker.sh landed" \
  && ok "check fails when the land script doesn't call tracker.sh landed" || say_fail "check should catch the land script. Exit $code: $out"
echo '.agents/flow/tracker.sh landed HEAD' >> dev/land.sh
out="$($T check 2>&1)"; code=$?
[ "$code" -eq 0 ] && ok "check passes once the land script calls it" || say_fail "check should pass now. Exit $code: $out"
echo "TRACKER_DONE_STATE='Shipped'" >> .agents/local/tracker.sh
out="$($T check 2>&1)"; code=$?
[ "$code" -eq 2 ] && echo "$out" | grep -q 'TRACKER_DONE_STATE is "Shipped"' \
  && ok "check catches a done state the team doesn't have" || say_fail "check should catch Shipped. Exit $code: $out"
sed -i.bak '/Shipped/d' .agents/local/tracker.sh && rm -f .agents/local/tracker.sh.bak
out="$($T history DRI-1 2>&1)"; all="$all$out"
echo "$out" | grep -q 'Todo -> Done' && echo "$out" | grep -q 'Done -> Todo' \
  && ok "history lists DRI-1's state changes" || say_fail "history should show DRI-1's moves: $out"

# 14. doctor.sh runs the check when the tracker is on.
out="$(.agents/shared/doctor.sh 2>&1)"
echo "$out" | grep -q '^TRACKER READY' && ok "doctor.sh runs tracker.sh check" || say_fail "doctor.sh should print TRACKER READY: $out"
out="$(env -u LINEAR_API_KEY .agents/shared/doctor.sh 2>&1)"
echo "$out" | grep -q '^WARN: .*LINEAR_API_KEY' && ok "doctor.sh warns, not fails, without the key on this machine" \
  || say_fail "doctor.sh without the key should warn: $out"

# 15. The key never shows.
echo "$all" | grep -qF "$FAKE_KEY" && say_fail "the API key was printed." || ok "the API key is never printed"

if [ "$fail" -ne 0 ]; then
  echo "RESULT: FAIL"
  exit 1
fi
echo "RESULT: OK"
