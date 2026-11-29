# Carries a project's tailored blocks into a new SKILL.md during an update.
#
# Usage: awk -f keep-tailored.awk <installed SKILL.md> <base SKILL.md> <new SKILL.md>
#   installed: the project's SKILL.md before the update.
#   base:      the library's SKILL.md that the project installed, or /dev/null
#              when it isn't known.
#   new:       the library's SKILL.md being installed now.
#
# A block starts at a "<!-- TAILOR" comment line. It ends after the first
# fenced code block or list that follows, or just before the next heading or
# TAILOR comment. Blocks are matched by their comment line.
#
# The new file is printed with the installed block in place of the new one,
# wherever the project changed it. A block counts as changed when it differs
# from the base, or from the new file when the base isn't known.
# On stderr it prints "KEPT: <comment>" for each block kept, and
# "LOST: <comment>" for a changed block whose comment the new file no longer
# has. It exits 3 when any block would be lost.

function key(line) { gsub(/^[ \t]+|[ \t]+$/, "", line); return line }

# Reads lines of file number f from position i (the comment line) and returns
# the index just past the block's end.
function block_end(f, i, n,    j, st, l) {
  st = "prose"
  for (j = i + 1; j <= n; j++) {
    l = L[f, j]
    if (st == "prose") {
      if (l ~ /^#/ || l ~ /^<!-- TAILOR/) return j
      if (l ~ /^```/) { st = "fence"; continue }
      if (l ~ /^- /) { st = "list"; continue }
    } else if (st == "fence") {
      if (l ~ /^```/) return j + 1
    } else if (st == "list") {
      if (l ~ /^[ \t]*$/) return j
    }
  }
  return n + 1
}

function text(f, a, b,    s, j) {
  s = ""
  for (j = a; j < b; j++) s = s L[f, j] "\n"
  return s
}

# An empty base file has no lines, so name each file by its argument.
FNR == 1 { fi = (FILENAME == ARGV[1]) ? 1 : (FILENAME == ARGV[2]) ? 2 : 3 }
{ L[fi, FNR] = $0; N[fi] = FNR }

END {
  # fi: 1 installed, 2 base, 3 new. An empty base file leaves N[2] unset.
  for (f = 1; f <= 3; f++) {
    for (i = 1; i <= N[f]; i++) {
      if (L[f, i] ~ /^<!-- TAILOR/) {
        k = key(L[f, i]); e = block_end(f, i, N[f])
        B[f, k] = text(f, i, e); HAS[f, k] = 1
        if (f == 3) END3[i] = e
        if (f == 1) ORDER[++nk] = k
      }
    }
  }
  lost = 0
  for (x = 1; x <= nk; x++) {
    k = ORDER[x]
    if (N[2] > 0 && HAS[2, k]) changed = (B[1, k] != B[2, k])
    else changed = (B[1, k] != B[3, k])
    if (!changed) continue
    if (!HAS[3, k]) { print "LOST: " k > "/dev/stderr"; lost = 1; continue }
    if (B[1, k] != B[3, k]) { KEEP[k] = 1; print "KEPT: " k > "/dev/stderr" }
  }
  if (lost) exit 3
  for (i = 1; i <= N[3]; i++) {
    k = key(L[3, i])
    if ((i in END3) && (k in KEEP)) {
      printf "%s", B[1, k]
      i = END3[i] - 1
      continue
    }
    print L[3, i]
  }
}
