# Test 48: the suite's own assertions (v0.9.8).
#
# Under `set -e` an assertion written as `[ a ] && [ b ]` does not stop the script when the FIRST test is false, and a
# command negated with `!` never stops it.  Until v0.9.7 about 120 assertions in this suite had one of those two
# forms and so could not fail.  tools/tests/assert_lint.py rewrites them (one statement per test;
# `if cmd; then false; fi` for a negated one); this group keeps new ones out.

echo "Test 48: no assertion that set -e ignores (a && b chains, negated commands)"

# 43a. the shell really behaves this way: both forms run to the end, the rewritten forms stop
if ! bash -c 'set -e; [ 1 = 2 ] && [ 1 = 1 ]; echo reached' | grep -q reached; then false; fi
if ! bash -c 'set -e; ! true; echo reached' | grep -q reached; then false; fi
if bash -c 'set -e; [ 1 = 2 ]; [ 1 = 1 ]; echo reached' | grep -q reached; then false; fi
if bash -c 'set -e; if true; then false; fi; echo reached' | grep -q reached; then false; fi

# 43b. the checker finds both forms and leaves guarded commands and conditions alone
LINT_TMP="$TEST_DIR/lint"
mkdir -p "$LINT_TMP"
printf '%s\n' '[ "$A" = 1 ] && [ "$B" = 2 ]' '! grep -q x "$F"' > "$LINT_TMP/bad.sh"
printf '%s\n' '[ -n "$P" ] && kill "$P"' 'if [ "$A" = 1 ] && [ "$B" = 2 ]; then :; fi' '[ "$A" = 1 ]' \
    'grep -q x "$F" || true' > "$LINT_TMP/good.sh"
if python3 tools/tests/assert_lint.py --check "$LINT_TMP/bad.sh" > "$LINT_TMP/bad.out"; then false; fi
grep -q "total 2" "$LINT_TMP/bad.out"
python3 tools/tests/assert_lint.py --check "$LINT_TMP/good.sh" > "$LINT_TMP/good.out"
grep -q "total 0" "$LINT_TMP/good.out"
python3 tools/tests/assert_lint.py "$LINT_TMP/bad.sh" > /dev/null
[ "$(sed -n 1p "$LINT_TMP/bad.sh")" = '[ "$A" = 1 ]' ]
[ "$(sed -n 2p "$LINT_TMP/bad.sh")" = '[ "$B" = 2 ]' ]
[ "$(sed -n 3p "$LINT_TMP/bad.sh")" = 'if grep -q x "$F"; then false; fi' ]

# 43c. the suite itself is clean
if ! python3 tools/tests/assert_lint.py --check tests/run_tests.sh tests/groups/*.sh > "$LINT_TMP/suite.out"; then
    grep -v "0 lines rewritten" "$LINT_TMP/suite.out" | head -40
    false
fi
grep -q "total 0" "$LINT_TMP/suite.out"
echo "  ok   (both forms shown to be ignored by set -e; checker finds them; suite has none)"
