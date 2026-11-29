# Profile: pytest, from .agents/setup/profiles/pytest/.
ACCEPT_CMD='python3 -m pytest -v acceptance'
RAN_PATTERN='::(test[A-Za-z0-9_]*)[^ ]* (PASSED|FAILED|ERROR)'
FAIL_PATTERN='^(FAILED|ERROR) [^ ]*::([A-Za-z0-9_]+)'
PASS_LINE='PASSED'
FAIL_LINE='FAILED|ERROR'
UNIT_CMD='python3 -m pytest -v tests'
UNIT_FAIL_PATTERN='^(FAILED|ERROR) [^ ]*::([A-Za-z0-9_]+)'
UNIT_SUMMARY='[0-9]+ (passed|failed|errors?)[^=]* in [0-9.]+s|no tests ran in [0-9.]+s'
