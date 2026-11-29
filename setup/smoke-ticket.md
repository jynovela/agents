# SMOKE-1: Rehearse the agents on this project

Copy this file to `.tickets/SMOKE-1.md` and fill in each `<...>` from
`AGENTS.md`. Delete a criterion that doesn't fit, and say why in the
install report. This ticket is a rehearsal: it proves every agent and
every check works on this project's own stack, while a person can still
answer questions.

## Story

As the owner, I want one tiny ticket to go through every agent, so that the
first real ticket doesn't stop on a setup problem when no one is around.

## Acceptance criteria

- C1: `<the "Health check" command from AGENTS.md>` succeeds while the app
  runs, and `<the health URL or command>` returns `<the exact healthy
  output, for example {"status":"ok"}>`.
- C2: `<the project's main architecture or README doc>` has a line that
  names the command that runs the acceptance tests:
  `<the "Acceptance tests" command from AGENTS.md>`.
- C3 (only for a project with screen specs in `design/`): the screen
  `<a screen spec path>` shows the link `<link text>` to `<path>`, as that
  spec draws it.
