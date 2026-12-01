# Retros (optional)

A retro looks back at how tickets were built: where the time went, how often
work came back from review, and how long tickets waited for you. It needs
records. This guide turns on the capture that keeps them. It's off by
default, and a project that never turns it on sees no change except the
event log.

## What is always on

`ticket.sh` writes one line per step to `.runs/events.jsonl`: each start,
check, ASK, resume, return and DONE, with the time. See "Event log" in
`.agents/flow/pipeline.md`. It stays in the checkout, out of git, and costs a
few lines per step. Set `AGENTS_EVENTS=0` to turn it off.

## Turn on the capture

`.runs/` and the Claude Code transcripts live only on the machine that ran
the ticket. A cloud container reset loses them. The capture copies them to a
records folder after every DONE and every ASK, with secrets removed.

1. Install `python3` (3.9 or later) and `gitleaks`. The session-start script
   installs gitleaks. See `.agents/setup/security.md`.
2. Pick a records folder **outside every git repository**, for example
   `$HOME/build-records`, or a project-files folder that all your lanes can
   write. The capture refuses a folder inside a repo, so records can't be
   committed.
3. In `.agents/local/ticket.sh`, add:

   ```bash
   RETRO_CAPTURE_CMD='.agents/shared/retro-capture.sh --dest "$HOME/build-records"'
   ```

   With parallel lanes, give each one a name: add `--lane lane1`.
4. Run `.agents/shared/doctor.sh`. It prints `CAPTURE READY`, or says what's
   missing.
5. Commit the settings file with an approval file. `.agents/local/` is
   guarded, so an agent can't loosen the capture later. See "Approving
   guarded changes" in `.agents/setup/lint.md`.

Each capture takes about 10 to 80 seconds and no model tokens. `ticket.sh`
waits for it, prints one line, and goes on. A failed capture prints
`CAPTURE FAILED:` and never changes the ticket's outcome. The output is in
`.runs/<id>/capture.txt`, and each run's cost is in
`<records>/capture-log.tsv`.

Your coordinator's safety check may stop the first capture and ask you,
because the capture reads `.env` files and copies transcripts. Approve it
once per lane.

## What it copies

- `.runs/` from each checkout, with the original file times, and the git
  reflog and log.
- The Claude Code transcripts of the sessions that worked in the checkout:
  those whose transcript names the checkout's path, with their subagents. A
  session that started in a parent folder and changed into the checkout
  counts. Transcripts of your other projects are never copied.
- Those sessions' background command output, when Claude Code kept it in
  its temp folder. That location isn't documented, so it's skipped when
  it's missing.

Hermes transcripts aren't copied yet. Hermes runs still get their full
ticket timeline from the event log.

## Turn the records into numbers

```bash
.agents/shared/retro-analyze.sh --records "$HOME/build-records" --since 2026-12-01 --until 2026-12-08
```

It writes `tickets.csv`, `steps.csv`, `events.csv` and `summary.md` under
`<records>/analysis/`, in seconds and with no model tokens. The ticket
timeline (steps, checks, ASKs and the wait for you, returns, DONE) comes only
from the event log. Transcripts add model time, test time, poll loops and
tokens. A ticket built before the event log existed shows as "no event log",
never as a guess. The counting rules are at the top of the script.

## Run a retro

Install the `retro` skill (`install.sh <project> retro`), then ask your
coordinator: "Run the retro skill." It runs the analysis for the window
since the last retro, reads transcripts only around the three biggest time
sinks, and writes `<records>/retro/<date>.md`: where the time went, the time
sinks with the transcript lines that show them, unexplained time, and at
most three actions, each with the number it should move. Its check fails on
a number the analysis doesn't hold, and on any action that removes or
loosens a test or a check.

Pick a cadence that fits the project, or none. Weekly suits a project that
ships every day. Every two weeks or monthly suits a slower one. Ways to
schedule it:

- **cron**, on a machine that can read the records folder:

  ```bash
  0 9 * * 1  cd /path/to/project && claude -p "Run the retro skill."
  ```

- **A Claude Code scheduled task**, with the same prompt and the project as
  its folder.
- **Hermes**: a scheduled card, or a cron line that starts Hermes in the
  project folder with the same prompt.

The analysis uses no model tokens. The retro itself reads `summary.md` and a
few transcript excerpts, and writes down its own token cost under "Cost:".

## Who may read the records

The capture removes secrets in four layers: values from the checkout's
`.env*` files, secret-named environment variables, everything gitleaks
finds, and then a second gitleaks scan that must come back clean, or nothing
is copied. Still:

- A secret that matches no pattern, such as a short password, can get
  through. Only people who may already read the project's `.env` may read
  the records folder.
- Personal data that an agent saw in command output, such as names and
  emails in test data, isn't removed. A project with real user data runs the
  capture only where there is no real data.
- The records grow with every capture. Delete old ones by hand. Claude Code
  also deletes old transcripts on its own after a while, so capture before
  that if you want them.

## Turn it off

Remove the `RETRO_CAPTURE_CMD` line from `.agents/local/ticket.sh`. The
records folder stays until you delete it.
