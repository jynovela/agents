#!/usr/bin/env bash
# Builds a throwaway git repo for testing Rigor-Agent on seeded-flaw plans.
# Usage: ./setup.sh [target-dir]   (default: /tmp/rigor-test)
# The target sits outside this repo so tools do not also load this repo's AGENTS.md or CLAUDE.md.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../.." && pwd)"
target="${1:-/tmp/rigor-test}"

if [ -e "$target" ]; then
  echo "Target $target already exists. For a clean run, remove it with: rm -rf \"$target\"" >&2
  exit 1
fi

mkdir -p "$target"
{
  echo "# AGENTS.md"
  echo
  echo "Project: AI experiments that decide how we do real work."
  echo
  sed -n '/^## Shared guardrails/,$p' "$root/AGENTS.md" | sed '/^<!-- agents:start -->$/,$d'
} > "$target/AGENTS.md"
"$root/install.sh" "$target" rigor-agent experiment-plan >/dev/null

for d in "$here"/p*/; do
  name="$(basename "$d")"
  mkdir -p "$target/experiments/$name"
  cp "$d/plan.md" "$target/experiments/$name/plan.md"
done

cd "$target"
git init -q -b main
git add -A
git -c user.name=sample -c user.email=sample@example.invalid commit -q -m "Eight experiment plans"
echo "Ready: $target"
