#!/usr/bin/env bash
# Fails when a script pipes text into "grep -q".
# grep -q stops reading at the first match. If the writer isn't done, it dies
# of a broken pipe, and with pipefail on the whole pipeline counts as "not
# found". With a list of 870 test names that hit about 1 lookup in 100 on a
# busy machine: a run with every test green failed, and a guard could miss a
# line it should report. Give grep the text with <<< instead.
# "| tail -1 | grep -q" and "head -1 <file> | grep -q" are fine: one line.
#
# Usage: tests/pipes.sh

set -uo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root" || exit 1

fail=0

# Prints "<line number>:<line>" for each bad pipe in file $1, comments aside.
# A pipe split over two lines counts too.
bad_pipes() {
  awk '
    {
      line = $0
      # A comment, or a pattern in embedded Python that only looks like a pipe.
      if (line ~ /^[[:space:]]*#/ || line ~ /re\.compile\(/) next
      if (prev ~ /[^|]\|[[:space:]]*\\?$/) line = "| " line
      prev = $0
      gsub(/\|\|/, ";;", line)
      gsub(/(head|tail) (-1|-n 1)( [^|]*)?\|/, ";", line)
      if (line ~ /\|[[:space:]]*[ef]?grep([[:space:]]+-[A-Za-z-]+)*[[:space:]]+(-[A-Za-z]*q|--quiet|--silent)/)
        print FNR ":" $0
    }' "$1"
}

# The finder itself: what it must report, and what it must leave alone.
tmp="$(mktemp)"
trap 'rm -f "$tmp"' EXIT
cat > "$tmp" <<'EOF'
echo "$list" | grep -q x
echo "$list" | grep -F -qx -- "$t"
echo "$list" |
  grep -Eq x
changed_files \
  | grep -qi x
# echo "$list" | grep -q x
grep -q x <<< "$list"
false || grep -q x file
echo "$out" | tail -1 | grep -q x
head -1 "$f" | grep -qx x
echo "$list" | grep x | sort
EOF
got="$(bad_pipes "$tmp" | cut -d: -f1 | tr '\n' ' ')"
if [ "$got" = "1 2 4 6 " ]; then
  echo "ok: finds a pipe into grep -q, on one line or two"
else
  echo "FAIL: the finder reported lines \"$got\", expected \"1 2 4 6 \""
  fail=1
fi

files="$(git ls-files -s -- '*.sh' setup/githooks | awk '$1 != "120000"' | cut -f2)"
[ -n "$files" ] || { echo "FAIL: found no scripts to check"; fail=1; }
hits=0
while IFS= read -r f; do
  [ "$f" = tests/pipes.sh ] && continue
  while IFS= read -r l; do
    [ -n "$l" ] || continue
    echo "FAIL: $f:$l"
    hits=$((hits + 1))
  done <<< "$(bad_pipes "$f")"
done <<< "$files"
if [ "$hits" -gt 0 ]; then
  echo "Write grep -q <pattern> <<< \"\$text\" instead: grep -q can close the pipe early, and pipefail turns that match into a miss."
  fail=1
else
  echo "ok: no script pipes text into grep -q"
fi

exit "$fail"
