#!/usr/bin/env bash
# Prints the approval lines for guarded files, to paste into an approval file
# in .agents/approvals/. Run it only after the person approved the change, on
# the exact content they approved.
#
# Usage: .agents/shared/approve.sh <file> [<file>...]
# A file that no longer exists gets a "deleted" line.
# See "Approving guarded changes" in .agents/setup/lint.md.

set -uo pipefail

[ "$#" -gt 0 ] || { echo "Usage: .agents/shared/approve.sh <file> [<file>...]" >&2; exit 2; }
root="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "Not a git repository." >&2; exit 2; }
prefix="$(git rev-parse --show-prefix)"
for f in "$@"; do
  path="$prefix$f"
  if [ -e "$f" ]; then
    echo "- $path $(git hash-object -- "$f")"
  else
    echo "- $path deleted"
  fi
done
