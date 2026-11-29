#!/usr/bin/env bash
# Writes .github/dependabot.yml for a project, with one entry for each package
# ecosystem it finds in the project root, plus github-actions. Also writes
# .github/workflows/dependabot-automerge.yml, which merges Dependabot pull
# requests once ci passes, except major updates. Neither file is ever
# overwritten.
#
# Usage: .agents/setup/dependabot.sh [<project-dir>]
#   project-dir: the project root. Default: the current folder.
#
# - No .github/dependabot.yml: writes one.
# - A file this script wrote (it starts with the "Written by" line below):
#   adds an entry for each ecosystem the project uses now and the file lacks.
#   Lines already in the file are never changed, so edits to them stay.
# - Any other file: changes nothing, and prints an ADD BY HAND block for each
#   ecosystem the file lacks.
#
# install.sh runs it on every install and update. It never commits, and it
# never changes a repository setting: Dependabot alerts and security updates
# are settings the person turns on (see "Dependabot" in
# .agents/setup/security.md).

set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
project="${1:-.}"
cd "$project"
file=".github/dependabot.yml"
marker="# Written by .agents/setup/dependabot.sh."

# Prints each ecosystem the project root uses, one per line.
ecosystems() {
  if [ -f bun.lock ] || [ -f bun.lockb ]; then
    echo bun
  elif [ -f package.json ]; then
    echo npm
  fi
  if [ -f uv.lock ]; then
    echo uv
  elif [ -f pyproject.toml ] || [ -f setup.py ] || [ -f Pipfile ] || ls requirements*.txt >/dev/null 2>&1; then
    echo pip
  fi
  [ -f go.mod ] && echo gomod
  [ -f Cargo.toml ] && echo cargo
  [ -f Gemfile ] && echo bundler
  [ -f composer.json ] && echo composer
  [ -f pom.xml ] && echo maven
  if [ -f build.gradle ] || [ -f build.gradle.kts ]; then echo gradle; fi
  [ -f Dockerfile ] && echo docker
  echo github-actions
}

# The entry for one ecosystem. See "Dependabot" in .agents/setup/security.md
# for why each line is there.
#
# Security updates are not grouped: each opens as soon as an advisory has a
# fix, whatever the schedule. Version updates come once a week, grouped, and
# each version only after it has been out for 7 days (a hijacked release is
# usually pulled within days, and minor and patch updates merge without a
# person). Lint tools come in their own group, because a change to them is a
# guarded change the lint guard fails on until a person approves it. Major
# updates come in their own group, so one breaking major doesn't hold back
# the safe updates, and the auto-merge workflow leaves them for review.
entry() {
  echo "  - package-ecosystem: \"$1\""
  echo "    directory: \"/\""
  echo "    schedule:"
  echo "      interval: \"weekly\""
  echo "      day: \"monday\""
  echo "      time: \"06:00\""
  echo "      timezone: \"Etc/UTC\""
  echo "    open-pull-requests-limit: 5"
  echo "    cooldown:"
  echo "      default-days: 7"
  echo "    groups:"
  if [ "$1" = github-actions ]; then
    echo "      github-actions:"
    echo "        patterns: [\"*\"]"
    return
  fi
  if [ "$1" != docker ]; then
    echo "      lint-tools:"
    echo "        patterns: [\"*lint*\", \"prettier*\", \"@biomejs/*\", \"ruff\", \"mypy\", \"black\"]"
  fi
  echo "      minor-and-patch:"
  echo "        patterns: [\"*\"]"
  echo "        update-types: [\"minor\", \"patch\"]"
  echo "      major-updates:"
  echo "        patterns: [\"*\"]"
  echo "        update-types: [\"major\"]"
}

has() {
  grep -Eq "package-ecosystem:[[:space:]]*[\"']?$1[\"']?[[:space:]]*\$" "$file"
}

automerge=".github/workflows/dependabot-automerge.yml"
if [ -f "$automerge" ]; then
  echo "$automerge already exists. Left as it is."
else
  mkdir -p .github/workflows
  cp "$here/dependabot-automerge.yml" "$automerge"
  echo "Created $automerge."
fi
ci_name=""
if [ -f .github/workflows/ci.yml ]; then
  ci_name="$(sed -n 's/^name:[[:space:]]*//p' .github/workflows/ci.yml | head -n 1 | tr -d "\"'")"
fi
if [ -n "$ci_name" ] && [ "$ci_name" != ci ]; then
  echo "TAILOR: .github/workflows/ci.yml is named \"$ci_name\". Set \"workflows: [$ci_name]\" in $automerge."
fi

if [ ! -f "$file" ]; then
  mkdir -p .github
  {
    echo "$marker"
    echo "# Weekly version updates, grouped. Security updates open right away, one"
    echo "# pull request per fix. .github/workflows/dependabot-automerge.yml merges"
    echo "# each one once ci passes, except major updates. Alerts and security updates"
    echo "# are repository settings: see \"Dependabot\" in .agents/setup/security.md."
    echo "# TAILOR: set timezone to the team's, such as America/Chicago."
    echo "version: 2"
    echo "updates:"
    for e in $(ecosystems); do entry "$e"; done
  } > "$file"
  echo "Created $file for: $(ecosystems | tr '\n' ' ')"
  exit 0
fi

missing=""
for e in $(ecosystems); do
  has "$e" || missing="$missing $e"
done
if [ -z "$missing" ]; then
  echo "$file already covers: $(ecosystems | tr '\n' ' ')"
  exit 0
fi

if [ "$(head -n 1 "$file")" = "$marker" ]; then
  [ -z "$(tail -c 1 "$file")" ] || echo >> "$file"
  for e in $missing; do entry "$e" >> "$file"; done
  echo "Added to $file:$missing"
else
  for e in $missing; do
    echo "ADD BY HAND: $file has no entry for $e. Add this under \"updates:\":"
    entry "$e"
  done
fi
