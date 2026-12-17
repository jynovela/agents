# Profile: pytest, from .agents/setup/profiles/pytest/.
ACCEPT_CMD='python3 -m pytest -v acceptance'
RAN_PATTERN='::(test[A-Za-z0-9_]*)[^ ]* (PASSED|FAILED|ERROR)'
FAIL_PATTERN='^(FAILED|ERROR) [^ ]*::([A-Za-z0-9_]+)'
PASS_LINE='PASSED'
FAIL_LINE='FAILED|ERROR'
UNIT_CMD='python3 -m pytest -v tests'
UNIT_FAIL_PATTERN='^(FAILED|ERROR) [^ ]*::([A-Za-z0-9_]+)'
# The summary without pytest's run time ("in 0.12s"): it differs on every run,
# so a report's "after:" line copied from one run never matched the check's own
# run. The counts still have to match exactly.
UNIT_SUMMARY='[0-9]+ (passed|failed|errors?)(, [0-9]+ [a-z]+)*|no tests ran'
