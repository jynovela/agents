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
  names the command that starts the app for development:
  `<the "Start the app" command from AGENTS.md>`. Don't use the test
  command here: a test that holds a test runner command, even as text to
  search for, fails Test-Agent's check against tests that run the whole
  suite.
- C3 (only for a project with screen specs in `design/`): the screen
  `<a screen spec path>` shows the link `<link text>` to `<path>`, as that
  spec draws it.
- C4 (only for a framework with route folders like `[id]`, such as
  Next.js): `GET <base URL>/api/smoke/<any id>` returns `<the exact body,
  for example {"id":"7"}>`, from a route file inside a folder named
  `[id]`, like `src/app/api/smoke/[id]/route.ts`. The route reads the
  `Authorization` header, so Review and Security must account for a risky
  line under a path with `[` and `]` in it.
- C5 (only for a project with page tests and a "Reset test data" command):
  a page test runs the reset command, then opens `<a page>` and sees
  `<exact text on it>`. It runs against the app the checks start, after
  other tests have run, which is where a dev server that reloads on file
  changes fails.

## SMOKE-2

After SMOKE-1 merges, copy this section to `.tickets/SMOKE-2.md` and run
it the same way. It proves one ticket's tests don't break the next one's.

- C1: `<the same route or page as SMOKE-1's C4 or C5, with a second
  value>` returns `<exact output>`. Its test goes in the same folder as
  SMOKE-1's tests. While it is red, before Implementer-Agent runs,
  SMOKE-1's tests must still pass.
