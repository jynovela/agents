# Test runner profiles

A profile holds the settings that tell the check scripts how to read one
test runner's output: which lines mean a test ran, passed, or failed, and
how the runner prints its summary. Pick one in INSTALL step 7, so every
agent reads your runner the same way.

| Profile | Runner | Runs |
| ------- | ------ | ---- |
| `unittest` | Python unittest | Unit and acceptance tests. These are the defaults. |
| `pytest` | pytest | Unit and acceptance tests |
| `vitest` | Vitest | Unit and acceptance tests |
| `jest` | Jest | Unit and acceptance tests |
| `playwright` | Playwright | Acceptance tests only |

Each profile folder has a `README.md` with the runner's quirks, and one
settings file per agent: `implementer-agent.sh` and `test-agent.sh`.

## Steps

Run these from the project root.

1. Find the runner of the "Acceptance tests" command in `AGENTS.md`. Pick
   its profile. If there are no acceptance tests, pick the profile of the
   "Unit tests" command.
2. Read the profile's `README.md`, and do what it says.
3. Copy the settings files into `.agents/local/`:

   ```sh
   mkdir -p .agents/local
   cp .agents/setup/profiles/<profile>/*.sh .agents/local/
   ```

   If `.agents/local/implementer-agent.sh` or `.agents/local/test-agent.sh`
   already exists, don't overwrite it. Put the profile's lines at the top
   of that file instead. A later line replaces an earlier one.
4. If the unit tests use a different runner, open that runner's profile.
   Copy every line that starts with `UNIT_` from its
   `implementer-agent.sh` to the end of `.agents/local/implementer-agent.sh`.
   Do the same for `test-agent.sh`.
5. In both files, set `ACCEPT_CMD` and `UNIT_CMD` to the "Acceptance tests"
   and "Unit tests" commands in `AGENTS.md`. Keep the reporter option the
   profile uses, such as `--reporter=list`: the patterns need it. Write
   `UNIT_CMD=''` when the project has no unit tests.
6. Run Test-Agent's check once to see that it reads the output:

   ```sh
   .agents/skills/test-agent/check.sh
   ```

   The "Acceptance tests" part must list each test with PASS or FAIL.

## Settings in a profile

- `ACCEPT_CMD`, `UNIT_CMD`: the test commands.
- `RAN_PATTERN`: a line for any test that ran. Its first group is the name.
- `FAIL_PATTERN`, `UNIT_FAIL_PATTERN`: a line for a failing test. The
  second group is the name.
- `PASS_LINE`, `FAIL_LINE`: the result line Implementer-Agent cites as
  evidence.
- `UNIT_SUMMARY`: the unit test summary line, such as `OK`.
- `PREPARE_CMD`: a command that readies a temporary checkout before tests
  run there. A checkout made with `git worktree` holds only tracked files.
  It runs inside the new checkout, and `$REPO_DIR` is the project folder.
- `SERIAL_CMD`: a prefix for every test command, so tickets in other
  worktrees take turns with a shared service, like one test database.
  Empty by default. See "Parallel tickets" in
  `.agents/flow/pipeline.md`.

Test names must be one word, like `test_c1_export_writes_rows`, in every
runner, so the patterns can find them.
