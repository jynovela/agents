# Made-up build records for tests/retro.sh

Nothing here is real. `records/` is what `retro-capture.sh` would write for
two lanes, and `expected/` is what `retro-analyze.sh` must make of it, for
the window 2026-11-30 to 2026-12-02.

What each part covers:

- `lane1/co1`, ITEM-1: a failed check and a retry, an agent's own static
  check, a check run cut off (a start with no end), a return from review,
  an ASK answered an hour later, two captures, and DONE.
- `lane1/co1`, ITEM-2: a second ticket in the same checkout.
- `lane1/co2`, ITEM-3: a ticket in a second checkout that overlaps ITEM-2
  and never finishes, so transcript work in the overlap is "unassigned".
- `lane2/old`, ITEM-9: an older project with no event log. It shows as
  "no event log", never as a guess.
- `sessions/lane1`: one transcript with a test run, a poll loop, model time,
  a long wait, and an unreadable line.
- One unreadable event-log line.

If you change `retro-analyze.sh` on purpose, run it on `records/` with
`--since 2026-11-30 --until 2026-12-02`, check the new output by hand, and
copy it into `expected/`.
