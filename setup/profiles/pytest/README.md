# Profile: pytest

## Commands

- Both commands need `-v`, so each test prints its own line with `PASSED`
  or `FAILED`: `python3 -m pytest -v acceptance`.
- Don't add `-q` or `--no-summary`. The checks read the
  `FAILED <file>::<test>` lines of the short summary.

## When there are no tests yet

pytest prints `no tests ran` and exits with code 5 when it finds no tests.
That still counts as working in INSTALL step 5.

## Virtual environments

The implementer check runs the tests a second time in a temporary
checkout, which holds only tracked files. If a command uses a project
folder like `.venv/bin/pytest`, link it in that checkout. Add this line to
`.agents/local/implementer-agent.sh` and `.agents/local/test-agent.sh`:

```sh
PREPARE_CMD='ln -s "$REPO_DIR/.venv" .venv'
```

## Other settings for this stack

Set the unit test command in these places too:

- `UNIT` in `.agents/local/lint-agent.sh`.
- The "Unit tests" line of `STEPS` in `.agents/local/build-agent.sh`.
- The unit test line in the command block of
  `.agents/skills/lint-agent/SKILL.md`.
