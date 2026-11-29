# Profile: Python unittest, from .agents/setup/profiles/unittest/.
# These are the script defaults, written out so each one is easy to change.
ACCEPT_CMD='python3 -m unittest discover -v -s acceptance -t .'
RAN_PATTERN='^(test[A-Za-z0-9_]*) \('
FAIL_PATTERN='^(FAIL|ERROR): ([A-Za-z0-9_]+)'
PASS_LINE='ok *$'
FAIL_LINE='FAIL|ERROR'
UNIT_CMD='python3 -m unittest discover -s tests -t .'
UNIT_FAIL_PATTERN='^(FAIL|ERROR): ([A-Za-z0-9_]+)'
UNIT_SUMMARY='^(OK|FAILED|NO TESTS RAN).*'
