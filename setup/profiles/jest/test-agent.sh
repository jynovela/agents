# Profile: Jest, from .agents/setup/profiles/jest/.
ACCEPT_CMD='npx jest --reporters=default --verbose acceptance'
RAN_PATTERN='^ +[^ A-Za-z0-9]+ ([A-Za-z_][A-Za-z0-9_]*)( \([0-9.]+ m?s\))?$'
FAIL_PATTERN='^ +(✕) ([A-Za-z_][A-Za-z0-9_]*)( \([0-9.]+ m?s\))?$'
UNIT_CMD='npx jest --reporters=default --verbose tests'
UNIT_FAIL_PATTERN='^ +(✕) ([A-Za-z_][A-Za-z0-9_]*)( \([0-9.]+ m?s\))?$'
PREPARE_CMD='cp -al "$REPO_DIR/node_modules" . 2>/dev/null || { rm -rf node_modules; cp -a "$REPO_DIR/node_modules" . 2>/dev/null; } || npm ci'
