# Profile: Playwright

Playwright runs the acceptance tests. It doesn't run unit tests, so add
the `UNIT_` lines of your unit test runner's profile, such as `vitest`
(step 4 in `.agents/setup/profiles/README.md`).

## Commands

- Keep `--reporter=list`. The default reporter in CI prints dots, which
  the checks can't read. The list reporter prints one line per test, like
  this:

  ```text
    ✓  2 acceptance/items.spec.ts:10:1 › test_c2_lists_items (1.2s)
  ```

- Name each test with one word: `test('test_c1_adds_item', ...)`. A name
  with spaces can't be matched.
- Keep acceptance tests in `acceptance/` or `e2e/`, so Test-Agent's check
  knows them.
- Set `workers: 1` in `playwright.config.ts` when the tests reset shared
  data, like one database. Two workers reset it under each other. When
  tickets run in parallel worktrees, also set `SERIAL_CMD` (see "Parallel
  tickets" in `.agents/flow/pipeline.md`).

## The app under test

Run the acceptance tests against a server that doesn't watch files. A dev
server like `next dev` recompiles and reloads open pages when a file
changes, and during a check run files change all the time: reset scripts
rewrite `.env.local`, other tickets' tests generate files, and the check
writes logs. A page that reloads mid-test fails with errors like
`Execution context was destroyed`, and a rerun by hand often passes.

1. Write a start script for a production build, like `dev/start-accept.sh`
   that runs `next build && next start` in the background and returns once
   the health check passes. Make `dev/stop.sh` stop it too. Put it in
   `AGENTS.md` as "Acceptance app".
2. In `.agents/local/implementer-agent.sh` and `.agents/local/test-agent.sh`:

   ```sh
   ACCEPT_START='dev/start-accept.sh'
   APP_LOG='.dev/app.log'
   ```

   Set `APP_LOG` to the file the start scripts write the app's output to.
   The checks then print any line matching `RELOAD_PATTERN` (compiles,
   reloads, restarts) that the app logs while the tests run.

A build takes about a minute for each start, and the Implementer check
starts the app twice. If that is too slow, leave `ACCEPT_START` empty and
keep `APP_LOG` set, so a reload at least shows up in the check output.

Tests and reset scripts must not write inside `src/`, or to files the dev
server watches (`.env*`, `next-env.d.ts`, `next.config.*`), while the app
runs. A test that needs generated files writes them to a temp folder.

## When there are no tests yet

Playwright prints `Error: No tests found` and exits with code 1, so CI
can't pass. Add one smoke test of the health route before the first push,
such as `acceptance/health.spec.ts`:

```ts
import { test, expect } from "@playwright/test";

test("test_health_ok", async ({ request }) => {
  const res = await request.get("/");
  expect(res.ok()).toBeTruthy();
});
```

Change `/` to the project's health route. It needs `baseURL` set in
`playwright.config.ts`.

## Installed packages

The checks run tests a second time in a temporary checkout, which has no
`node_modules`. `PREPARE_CMD` in this profile copies it in as hard links,
and runs `npm ci` if that fails. Don't use a symlink: Turbopack refuses
one. Change `npm ci` to `pnpm install --frozen-lockfile` or `yarn install
--frozen-lockfile` if the project uses those. If the browsers aren't
installed, run `npx playwright install chromium` once, after asking the
user.

## Environment variables

Implementer-Agent may not change the test runner's config, so load the
project's env file there once, at setup, instead of in every test file.
Add these lines to the top of `playwright.config.ts` (Node 20.12 or newer):

```ts
import { existsSync } from "node:fs";
if (existsSync(".env.local")) process.loadEnvFile(".env.local");
```

Change `.env.local` to the file the project uses. The test processes the
runner starts inherit the variables. Never commit the env file.

## Other settings for this stack

The lint commands come from `.agents/setup/lint.md`. The unit test
settings come from the unit test runner's profile.
