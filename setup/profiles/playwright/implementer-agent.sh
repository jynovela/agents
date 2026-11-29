# Profile: Playwright, from .agents/setup/profiles/playwright/.
# Playwright runs the acceptance tests only. Add the UNIT_ lines from the
# profile of your unit test runner at the end of this file.
ACCEPT_CMD='npx playwright test --reporter=list'
RAN_PATTERN='^ +[^ A-Za-z0-9]+ +[0-9]+ .*› ([A-Za-z_][A-Za-z0-9_]*) \('
FAIL_PATTERN='^ +(✘) +[0-9]+ .*› ([A-Za-z_][A-Za-z0-9_]*) \('
PASS_LINE='✓.*\([0-9.]+m?s\) *$'
FAIL_LINE='✘'
PREPARE_CMD='cp -al "$REPO_DIR/node_modules" . 2>/dev/null || { rm -rf node_modules; cp -a "$REPO_DIR/node_modules" . 2>/dev/null; } || npm ci'
