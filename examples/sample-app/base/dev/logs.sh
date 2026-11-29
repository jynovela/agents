#!/usr/bin/env bash
# Prints the last lines of the service log. Usage: dev/logs.sh [lines]
# When the app never started there is no log yet: it says so and exits 0, so
# CI's log step doesn't bury the real error under a second one.
cd "$(dirname "$0")/.."
if [ ! -f logs/server.log ]; then
  echo "no app log: logs/server.log doesn't exist, so the app never started."
  exit 0
fi
tail -n "${1:-20}" logs/server.log
