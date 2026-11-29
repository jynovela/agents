#!/usr/bin/env bash
# Checks that this clone runs the project's git hooks, and that the tools the
# hooks need are installed. A fresh clone has hooks off until someone runs
# .agents/shared/session-start.sh, so every guardrail in the hook is skipped
# without a word.
#
# Usage, from anywhere in the project: .agents/shared/hooks-check.sh
# Exit code 0 means the hooks will run. Any problem prints FAIL and exits 1.
# A project that never set up .githooks/ passes: there is nothing to turn on.
# It changes nothing.

set -uo pipefail

root="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "FAIL: this folder is not a git repository."; exit 1; }
cd "$root"

if [ ! -f .githooks/pre-commit ]; then
  echo "No .githooks/pre-commit in this project, so there are no hooks to turn on."
  exit 0
fi

status=0
hooks="$(git config --get core.hooksPath || true)"
if [ "$hooks" != ".githooks" ]; then
  echo "FAIL: git hooks are off in this clone (core.hooksPath is \"$hooks\", not \".githooks\"). The secret scan and the guards won't run on commits. Fix: run .agents/shared/session-start.sh"
  status=1
fi
if grep -q 'secret-scan' .githooks/pre-commit && ! command -v gitleaks >/dev/null 2>&1; then
  echo "FAIL: gitleaks is not installed, and the pre-commit hook needs it, so every commit will be blocked. Fix: run .agents/shared/session-start.sh"
  status=1
fi
[ "$status" -eq 0 ] && echo "Git hooks are on, and the tools they need are installed."
exit "$status"
