# Profile: Python unittest

The check scripts use these values by default. Copy the files anyway, so
each value is in one place and easy to change.

## Commands

- Acceptance tests need `-v`, so each test prints its own line:
  `python3 -m unittest discover -v -s acceptance -t .`
- Each test folder needs an `__init__.py`, or discovery fails.

## When there are no tests yet

From Python 3.12, unittest prints `NO TESTS RAN` and exits with code 5
when it finds no tests. That still counts as working in INSTALL step 5.

## Other settings for this stack

The role files already use Python defaults. If the project uses another
linter than Ruff, follow `.agents/setup/lint.md`.
