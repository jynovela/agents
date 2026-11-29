# What to adopt after an update

An update replaces the library files, but it never changes a project's own
`AGENTS.md`, `.agents/local/`, CI workflow, or `.claude/settings.json`. Some
changes only take effect when you copy them into those files. This list
says which ones, newest first. `install.sh` prints the sections dated on or
after the library commit you had installed before.

Each item says what to do. Skip an item that doesn't fit the project.

## 2026-11-29

- **CI lint guard blocks.** In `.github/workflows/ci.yml`, the lint guard
  step must not have `continue-on-error`. Copy the step from
  `.agents/setup/ci.yml`. From then on, a guarded change without an
  approval file fails CI, including one committed with the hook skipped.
- **Session start hook.** If `.claude/settings.json` already existed,
  `install.sh` printed `ADD BY HAND` for it. Add the `SessionStart` hook
  from "Session start" in `.agents/setup/lint.md`, so every session has the
  git hooks on.
- **App log and acceptance app.** In `.agents/local/implementer-agent.sh`
  and `.agents/local/test-agent.sh`, set `APP_LOG` to the dev server's log
  file, so a reload during a test shows in the check output. Set
  `ACCEPT_START` to a start command for a server that doesn't watch files,
  such as `next build && next start`, to run the checks against it. Copy
  the "Acceptance app" line from the agents repo's `AGENTS.md` into
  **Dev environment** in yours, with that command or `None`.
- **Guardrails 2 and 5.** Copy both from the agents repo's `AGENTS.md` into
  yours: 2 allows running the secrets pull script, 5 says a guarded change
  needs an approval file.
- **Install dependencies.** Add `- Install dependencies: <command or None>`
  under **Commands** in `AGENTS.md`, such as `npm ci`.
- **Ticket branches are pushed.** `ticket.sh` pushes the ticket branch after
  each committed step. Make sure CI runs only on pull requests and on
  pushes to main, or each push starts a run. To turn pushing off, write
  `PUSH_BRANCH=0` in `.agents/local/ticket.sh`.
- **Standing approvals.** Before an unattended run, the person can approve
  some stops in advance in `.agents/local/standing-approvals.md`. See
  "Before an unattended run" in `.agents/flow/pipeline.md`. Nothing to do
  until then.
- **Tailored commands are kept.** A block you changed under a `TAILOR`
  comment in a `SKILL.md` now survives an update. Nothing to do.
