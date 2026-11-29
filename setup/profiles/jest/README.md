# Profile: Jest

## Commands

- Keep both `--reporters=default` and `--verbose`. Jest 30 hides the
  per-test lines when it detects an AI agent, unless the reporter is named.
  With both, it prints one line per test, like this:

  ```text
    ✓ test_c1_adds_item (2 ms)
  ```

- Name each test with one word: `test('test_c1_adds_item', ...)`. A name
  with spaces can't be matched.

## When there are no tests yet

Jest prints `No tests found, exiting with code 1`. That counts as working
in INSTALL step 5. For CI to pass before tests exist, add
`--passWithNoTests` to the CI command, or add one test.

## Installed packages

The checks run tests a second time in a temporary checkout, which has no
`node_modules`. `PREPARE_CMD` in this profile copies it in as hard links,
and runs `npm ci` if that fails. Change `npm ci` to `pnpm install
--frozen-lockfile` or `yarn install --frozen-lockfile` if the project uses
those.

## Environment variables

Implementer-Agent may not change the test runner's config, so load the
project's env file there once, at setup, instead of in every test file.
Add these lines to the top of `jest.config.js` (Node 20.12 or newer):

```js
const { existsSync } = require("node:fs");
if (existsSync(".env.local")) process.loadEnvFile(".env.local");
```

In a `jest.config.ts` or an ES module config, use `import { existsSync }
from "node:fs";` for the first line.

Change `.env.local` to the file the project uses. The test processes the
runner starts inherit the variables. Never commit the env file.

## Other settings for this stack

- Set `UNIT` in `.agents/local/lint-agent.sh`, and the "Unit tests" line
  of `STEPS` in `.agents/local/build-agent.sh`, to the unit test command.
- In `.agents/skills/lint-agent/SKILL.md`, change the unit test line of the
  command block to the same command. The lint commands come from
  `.agents/setup/lint.md`.
