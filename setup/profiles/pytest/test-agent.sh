# Profile: pytest, from .agents/setup/profiles/pytest/.
ACCEPT_CMD='python3 -m pytest -v acceptance'
RAN_PATTERN='::(test[A-Za-z0-9_]*)[^ ]* (PASSED|FAILED|ERROR)'
FAIL_PATTERN='^(FAILED|ERROR) [^ ]*::([A-Za-z0-9_]+)'
UNIT_CMD='python3 -m pytest -v tests'
UNIT_FAIL_PATTERN='^(FAILED|ERROR) [^ ]*::([A-Za-z0-9_]+)'
