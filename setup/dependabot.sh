#!/usr/bin/env bash
# Writes .github/dependabot.yml for a project, with one entry for each package
# ecosystem it finds in the project root, plus github-actions.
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

# The entry for one ecosystem.
#
# Security updates are what matter. They open as soon as an advisory is
# published, whatever the schedule says, grouped into one pull request per
# ecosystem.
#
# Version updates stay quiet: once a month, at most 2 open at a time, and
# each version only after it has been out for 7 days (a hijacked release is
# usually pulled within days). Minor and patch updates come as one pull
# request. Lint tools come in their own pull request, because a change to
# them is a guarded change that needs the person's approval (see "Approving
# guarded changes" in .agents/setup/lint.md). Major updates come one at a time.
entry() {
  echo "  - package-ecosystem: \"$1\""
  echo "    directory: \"/\""
  echo "    schedule:"
  echo "      interval: \"monthly\""
  echo "    open-pull-requests-limit: 2"
  echo "    cooldown:"
  echo "      default-days: 7"
  echo "    groups:"
  echo "      security:"
  echo "        applies-to: security-updates"
  echo "        patterns: [\"*\"]"
  if [ "$1" != github-actions ] && [ "$1" != docker ]; then
    echo "      lint-tools:"
    echo "        patterns: [\"*lint*\", \"prettier*\", \"@biomejs/*\", \"ruff\", \"mypy\", \"black\"]"
    echo "        update-types: [\"minor\", \"patch\"]"
  fi
  echo "      minor-and-patch:"
  echo "        patterns: [\"*\"]"
  echo "        update-types: [\"minor\", \"patch\"]"
}

has() {
  grep -Eq "package-ecosystem:[[:space:]]*[\"']?$1[\"']?[[:space:]]*\$" "$file"
}

if [ ! -f "$file" ]; then
  mkdir -p .github
  {
    echo "$marker"
    echo "# Security updates open right away. Version updates come monthly and grouped."
    echo "# Turning on alerts and security updates is a repository setting, not this"
    echo "# file: see \"Dependabot\" in .agents/setup/security.md."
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
