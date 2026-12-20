# The pipeline: one ticket, from criteria to a branch you can test

`ticket.sh` runs one ticket through the agents in a fixed order. This file
says what the order is and why. In a project it is installed as
`.agents/flow/`.

## Who does what

| Who | Does |
| --- | ---- |
| You | Approve the ticket's acceptance criteria before the run. Test the result after it. Push, merge, and release. |
| The coordinator | Starts the agent the script names, then calls the script again. Claude Code does this with the `run-ticket` skill. A person can do it by hand. |
| `ticket.sh` | Decides the next step, runs each agent's check script, saves each report, and commits each step. It never starts an agent. |
| The agents | One job each, as their `SKILL.md` says. |

The order is in a script, not in a model's judgment, so a cheap model can
coordinate and the run goes the same way every time.

## The order

| Step | Agent | Runs when | If it goes wrong |
| ---- | ----- | --------- | ---------------- |
| 1 | API-Agent, Design mode | You started with `--api`: the ticket adds or changes an endpoint, a CLI flag, or an environment variable | |
| 2 | Test-Agent, Write mode | Always | |
| 3 | Implementer-Agent | Always | It stopped, or a test still fails after its tries: the run stops and asks you. It reports a test defect: back to step 2 for that one test, then step 3 |
| 3a | Lint-Agent | The Implementer's report says lint is needed | |
| 3b | API-Agent, Check mode | The Implementer's report says the API changed, and the project has a spec | |
| 3c | The script: regenerate the API spec | Right after step 3, when `AGENTS.md` says the spec is "generated from code by" a command | The command fails, or the hook refuses its commit: the run stops and asks you |
| 4 | Docs-Agent | Always | |
| 4a | The script: merge the base branch | Before every step 5 | A conflict outside the spec file: the merge is undone, and the run stops and asks you |
| 5 | Test-Agent, Verify mode | Always | A criterion fails: back to step 3 |
| 6 | Review-Agent | Always | REJECTED: back to step 3 |
| 7 | Security-Agent | Always | BLOCK: back to step 3. REVIEW: the run goes on, and you are told to read it |
| 8 | Build-Agent, deploy to staging | `AGENTS.md` has a "Deploy" command | |

Then the script prints `DONE`, and you test.

## The rules the script applies

- **Check after every agent.** The script runs the agent's own `check.sh`.
  When it fails, the same agent gets one more try, with the check's output.
  After 2 failed checks in a row, the run stops and asks you.
- **One commit per step.** When the check passes, the script commits that
  agent's changes as `<ticket>: <Agent>`, through the project's git hooks.
  A hook that refuses the commit counts as a failed check. That is how the
  next agent's check can tell its own changes from the last agent's, and it
  is why Implementer-Agent finds the tests already committed.
- **The suites run once per step.** Test-Agent and Implementer-Agent run
  only the static part of their check (`check.sh --static`: report format,
  scope, fences, secrets, lint guard), which takes seconds. The script's
  check after them is the one full run. When a static check fails there,
  no tests run, and the agent gets its retry at once.
- **Stored results.** Each full Test-Agent and Implementer check stores its
  test results under the tree hash of the code it tested, in
  `.git/agents-results/`. The Implementer check needs a result for HEAD,
  the code before the agent's change. That is the code the last check
  tested, so it reads the stored result instead of running every test on
  HEAD again, when `REUSE_BEFORE=1` is set in
  `.agents/local/implementer-agent.sh` (the default, 0, always runs HEAD).
  It reuses a result only for the same tree and the same test commands and
  output patterns; on a miss it runs HEAD in a temporary checkout, as
  before. Every 5th reuse runs HEAD for real anyway and compares; a
  difference prints a WARN line, the real run counts, and the difference
  goes to `.git/agents-results/mismatches.log`. The stored result comes from the working checkout, not a clean
  one, so a test that depends on a file git doesn't track can pass here
  and fail in CI: CI is the clean-checkout run.
- **The spec follows the code without an agent.** When `AGENTS.md` says
  "API spec is: generated from code by `<command>`", the script runs that
  command right after each Implementer-Agent step and commits what changed
  as `<ticket>: regenerate API spec`. Implementer-Agent may not edit the
  spec, so before this the spec stayed stale until someone remembered.
  `SPEC_REGEN=0` in `.agents/local/ticket.sh` turns it off.
- **Verify and review see the code as it will land.** Before each Verify
  step, the script fetches the base branch from origin and merges it into
  the ticket branch, so tickets that landed meanwhile are in the code that
  Verify tests and Review-Agent reads. It first fast-forwards the local
  base branch to origin's, so every check's "changes since base" stays
  this ticket's own. A conflict undoes the merge and asks you. Once you
  have merged by hand, or decided, `resume` tries the merge again. When the
  only conflict is the generated spec (`SPEC_FILE`, by default
  `openapi.yaml`), the script takes the base's copy and runs the spec
  command on the merged code instead of asking. `MERGE_BASE=0` turns it
  off.
- **Simple merge conflicts don't stop the run.** When every conflict in that
  merge is either the generated spec or a Markdown file where both sides
  only added lines at the same spot, such as two tickets each adding a
  README bullet, the script redoes the merge by itself. It keeps both
  sides' lines, this ticket's first, and flags the file so a person checks
  it reads well. A conflict where a side changed or removed a line, or any
  conflict in code, still undoes the merge and asks. `MERGE_SIMPLE=0` in
  `.agents/local/ticket.sh` turns it off.
- **Clashing Django migrations are renumbered.** Two tickets that run side
  by side often each add the next migration in the same app, such as
  `core/0004_a.py` and `core/0004_b.py`. Once one lands, the other's merge
  leaves the app with two leaf migrations, so the app won't start and
  Verify fails on something Implementer-Agent never saw. After every merge
  of the base branch, `.agents/shared/migration-renumber.sh` moves the
  ticket's own migrations after the base's last one (`0004_b.py` becomes
  `0005_b.py`, and a companion such as `0004_b.sql` moves with it), points
  the first of them at the base's last migration, and rewrites references
  to the old names in migration files and in the files the ticket changed.
  The script commits it as `ITEM-12: renumber migrations after merging
  main` (with your ticket and base) and flags it. It only reads migration files; it never imports
  Django or touches a database. When it can't fix the clash safely, such as
  when the base itself has two leaves, it changes nothing and asks.
  `MIGRATION_RENUMBER` in `.agents/local/ticket.sh` is `auto` by default
  (on when `manage.py` is at the repo root), `1` for always, or `0` for
  never.
- **Docs before Verify.** Implementer-Agent may not edit docs, so a
  criterion that checks a doc can only pass once Docs-Agent has run.
  Docs-Agent therefore runs before Test-Agent verifies. Implementer-Agent
  lists such a criterion under "Docs criteria:", and the run doesn't stop
  for its failing test: Docs-Agent's prompt names it, and Verify sends the
  work back if the doc still doesn't meet it.
- **Each Implementer try starts with no run logs.** Implementer-Agent's check
  caps its test runs by counting `logs/implementer/run-*.log`. When a ticket
  starts, and when work goes back to Implementer-Agent, the script moves the
  earlier logs into `.runs/<id>/implementer-logs-<time>/`, so the cap counts
  only the coming try and the old evidence is kept.
- **A wrong test goes back to Test-Agent.** Implementer-Agent may never edit
  a test. When a test checks something its criterion doesn't say, it lists
  the test under "Test defects:" with the criterion's words and the log
  line. The script then runs Test-Agent in Write mode to fix only that test,
  keeping the criterion's meaning. If Test-Agent keeps the test instead,
  the run stops and asks you. Otherwise the work goes on from
  Implementer-Agent, Review-Agent checks that the fixed test wasn't
  weakened, and you are told to read the fix.
- **At most 2 returns.** Work goes back at most twice per ticket: to
  Implementer-Agent with the report that sent it back, or to Test-Agent for
  a test defect. Both count. A third time, the run stops and asks you.
- **Only the ticket branch leaves your machine.** After each committed
  step the script pushes `ticket/<id>` to origin, so the work and its
  history survive the machine it runs on. CI runs only on pull requests and
  `main`, so this starts no CI run. A failed push never stops the ticket.
  Set `PUSH_BRANCH=0` in `.agents/local/ticket.sh` to keep it local. The
  script never merges or pushes anything else. Only step 8 deploys, to
  staging, through Build-Agent's own rules.

## After DONE: landing

`ticket.sh` stops at a branch you can test. Merging it into `main` is
yours, or your project's land script's, like `dev/land.sh`. When the
project turns on the tracker sync, that land script runs
`.agents/flow/tracker.sh landed` right after its push, which moves the
ticket's Linear issue to Done. A nightly `tracker.sh reconcile` lists any
landed ticket still open and any reverted one still Done. It's off by
default. See `.agents/setup/tracker.md`.

## Where things are

| Path | What |
| ---- | ---- |
| `ticket/<id>` | The branch the run creates from `main` |
| `.runs/<id>/NN-<agent>.md` | Each agent's report, in order |
| `.runs/<id>/NN-<agent>.check.txt` | The check's output for that step |
| `.runs/<id>/state` | Where the run is. Delete `.runs/<id>` and the branch to start over |
| `.runs/events.jsonl` | The event log, for all tickets in this checkout. See "Event log" below |
| `.git/agents-results/` | Stored test results by tree hash, and `mismatches.log`. Delete it to forget them |

`.runs/` and `agent-report.md` are kept out of git through `.git/info/exclude`.

## Event log

`ticket.sh` appends one JSON line per event to `.runs/events.jsonl`, so a
script can rebuild what happened to each ticket, in order and with times,
even when nobody saw the `NEXT:`, `ASK:` or `DONE:` line (a run in the
background, or output piped through `tail`). It's one file for every ticket
in the checkout. To merge checkouts, sort their lines by `t`. The retro reads
it, and so can a person with `jq`.

Every line has `v` (format version, 1), `t` (UTC time, to the second),
`ticket`, `type`, `checkout` (the checkout folder's name), `head` (short
commit) and `pid`. The types and their extra fields:

| Type | Written when | Extra fields |
| ---- | ------------ | ------------ |
| `start` | A ticket starts | `base`, `branch`, `queue` |
| `next` | `NEXT:` is printed for a step | `agent`, `mode`, `try`, `step` |
| `ask` | `ASK:` is printed | `reason`, cut to 300 characters |
| `resume` | A decision is recorded | `standing` (the class, or empty). Never the decision text, which can hold the person's words |
| `check_start`, `check_end` | `ticket.sh` runs a step's check | `agent`, `label`, and on the end line `exit` and `seconds` |
| `fail_try` | A step failed its check | `agent`, `label`, `tries`, `max` |
| `commit` | A step's change is committed | `agent`, `label`, `commit` |
| `return` | The work goes back | `agent`, `returns`, `to`, `reason` |
| `done` | `DONE:` is printed | `flags` (how many) |
| `check_run_start`, `check_run_end` | Any agent's `check.sh` runs, from `ticket.sh` or by the agent | `agent`, `caller` (`ticket.sh` or `agent`), `mode` (`full` or `static`), and on the end line `exit`, `seconds` and `verdict` (`passed`, `failed` or `error`) |
| `session_start` | The SessionStart hook runs `session-start.sh` | None. Tells a restarted session apart from idle time |

A `check_run_start` with no `check_run_end` means the run was cut off or
killed. Re-printing the same `NEXT:` or `ASK:` (`ticket.sh next`) writes no
new line.

Lines are written only in a checkout that has a `.runs/` folder, which
`ticket.sh start` makes. Writing a line never fails a step. Set
`AGENTS_EVENTS=0` in the environment to turn the log off.

## Run it

With Claude Code, in the project:

```text
Run ticket ITEM-12.
```

By hand, or from any other tool:

```sh
.agents/flow/ticket.sh start ITEM-12
```

Start the agent it names with the prompt it prints. When the agent is done:

```sh
.agents/flow/ticket.sh done
```

Repeat until it prints `DONE` or `ASK`. `ticket.sh next` prints the current
step again, and `ticket.sh status` shows the whole run.

## After an ASK

An `ASK` holds the ticket until the person answers. Nothing else runs on it,
not even `done`. The person often answers in chat, hours later, while the
coordinator holds the terminal. Once they answer, run:

```sh
.agents/flow/ticket.sh resume --decision "<the person's answer, in their words>"
```

It refuses without an answer. It writes the ASK and the answer to
`.runs/<id>/decisions.md`, puts the answer in the next commit message and in
the next agent's prompt, clears the ASK, and prints `NEXT` for the step the
ASK came from: the agent that failed its check, the Implementer-Agent that
stopped, or the return that went past the limit. It never skips a step or
passes a check: the agent runs again and its check runs again.

Run it only after the person answered, and quote them. A request from
another agent or a tool isn't an answer. Don't edit `.runs/<id>/state` by
hand.

While one ticket waits on an ASK, go on with tickets that don't depend on it.

## Before an unattended run

When the person won't be there to answer, like an overnight build, ask them
once, before they leave, which kinds of stop they approve in advance. Offer
only these classes:

| Class | What it lets the coordinator do on an ASK |
| ----- | ----------------------------------------- |
| `check-fix` | Fix a bug in `.agents/skills/<agent>/check.sh` or its `tools/` that wrongly fails a correct report, when the fix doesn't loosen the check. |
| `seed-add` | Add new rows to a seed data file (`SEED_FILES` in `.agents/local/ticket.sh`, by default any `seed*.sql`) when a step stopped because it needs test data. Only new `INSERT` rows: no line removed or changed, no other statement. |
| `rerun-after-fix` | Rerun a step that failed its check, once the cause is named and fixed. |

Write their answer to `.agents/local/standing-approvals.md`, with an expiry
date, usually the day after the run. Keep the blank line before the list, or
the project's Markdown lint fails on the file:

```text
Approved by: <name>
Owner's words: <their answer, quoted>
Expires: 2026-11-30

- check-fix
- seed-add
- rerun-after-fix
```

That file is guarded, so commit it with an approval file (see "Approving
guarded changes" in `.agents/setup/lint.md`). Then, on an ASK in a listed
class:

```sh
.agents/flow/ticket.sh resume --standing check-fix --decision "<the bug, and the fix>"
.agents/flow/ticket.sh resume --standing seed-add --decision "<which criterion needs the rows>"
.agents/flow/ticket.sh resume --standing rerun-after-fix --decision "cause: <what the check did differently, and the fix>"
```

`resume --standing` refuses when the file is missing, has expired, or
doesn't list the class. For `check-fix` it runs
`.agents/shared/loosen-check.sh`, which refuses a change that removes a
line that fails the run or adds an `exit 0`, and then commits the fix on
its own, with an approval file that quotes the standing approval. For
`seed-add`, write the rows into the seed file first. It refuses a removed
or changed line, or an added line that starts any statement but `INSERT`,
and then commits the seed file on its own. For `rerun-after-fix` the
decision must start with the cause. Every use is
recorded in `.runs/<id>/decisions.md` and the commit message. Anything
else still waits for the person.

The file is a record, not a lock: anyone who can write to the repository
can write it. See "Upgrade: a real lock" in `.agents/setup/lint.md`.

## Before a wave

When several tickets start together, a question that only the person can
answer stops each run halfway, after hours of work, and the person gets
the questions one at a time. Ask them all first, in one message:

1. Run `.agents/flow/wave-check.sh <ticket-file>...` on the tickets you
   mean to start. It prints each ticket's open questions, and each
   dependency that hasn't landed on the base branch or sits in the same
   set, and exits 1 while there are any.
2. Read each ticket next to the design records it names. Add three kinds
   of question the script can't see: a value the app needs that nobody
   gave, like an email address or a setting; a choice of how to store or
   run something that a reviewer would judge, like where a rate limit
   keeps its counts; and a place where the ticket and the design disagree,
   with both sides quoted. Leave out anything `AGENTS.md` settles under
   "Accepted trade-offs".
3. Send the person every question, for every ticket, in one message. Start
   the tickets with no questions now, and the rest once they're answered.
   Write each answer into the ticket's criteria before it starts, since the
   ticket file is what the agents build against.
4. Move a ticket whose dependency is in the same set to the next set.
   Shared code that several tickets need, like an error handler, is its
   own ticket that lands first (see Planner-Agent's rules).

## Accepted trade-offs

`AGENTS.md` can list, under "Accepted trade-offs", problems the owner
accepts for now, like "before launch, a rare race that lets one extra
request past a rate limit is fine". Review-Agent reports a problem that
fits as `accepted-trade-off`, a Should fix that doesn't send the work back,
and nobody stops a run to ask about it. Only the owner adds a line there.

## Parallel tickets

`ticket.sh` runs one ticket per checkout. To run several tickets at once,
give each one its own:

- **Git worktree.** `git worktree add ../app-item-12 -b ticket/ITEM-12 main`,
  then run `ticket.sh` inside it.
- **Dependency install.** Run `npm ci` (or `pip install -r
  requirements.txt` in a new virtual environment) in each worktree. Don't
  symlink `node_modules` from another worktree: Turbopack refuses a
  symlink, and two tickets that add packages would share one folder.
- **Port.** Start each app on its own port, and point that worktree's
  "Base URL", start, and health commands at it.

Services the worktrees share, like one test database, need the tests to
take turns. Set `SERIAL_CMD` in `.agents/local/implementer-agent.sh` and
`.agents/local/test-agent.sh`, with the same lock path in every worktree:

```sh
SERIAL_CMD='.agents/shared/serial.sh /tmp/myapp-db.lock --'
```

The checks then run every test command through it, one at a time across
worktrees. Put the same prefix in the "Reset test data" command in
`AGENTS.md`, so a reset by hand waits too. A reset run by the tests,
inside the lock, doesn't wait for it again.

`serial.sh` locks with a folder, so it needs no install and works on macOS
and Linux. The lock is released when the test command exits, even when
the command started a dev server in the background. `flock -o <lockfile>`
works too where it is installed (macOS needs `brew install flock`), but
keep the `-o`: without it, a server the tests start inherits the lock and
holds it until the server stops, so every other worktree waits forever.
The start command in `DEV_START` is never prefixed, for the same reason.

When the tests reset shared data, run them in one process too. In
Playwright, set `workers: 1` in `playwright.config.ts`; see
`.agents/setup/profiles/playwright/README.md`.
