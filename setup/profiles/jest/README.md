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

## Other settings for this stack

- Set `UNIT` in `.agents/local/lint-agent.sh`, and the "Unit tests" line
  of `STEPS` in `.agents/local/build-agent.sh`, to the unit test command.
- In `.agents/skills/lint-agent/SKILL.md`, change the unit test line of the
  command block to the same command. The lint commands come from
  `.agents/setup/lint.md`.
