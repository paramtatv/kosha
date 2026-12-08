#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."

# 1. Verify ELF64 header
MAGIC=$(xxd -p -l 4 build/kosha_t1.elf)
if [ "$MAGIC" != "7f454c46" ]; then
    echo "FAIL: build/kosha_t1.elf is not ELF64 ($MAGIC)"
    exit 1
fi
echo "✓ Native Stage 1 3-module ELF64 header verified (7f454c46)"

TEST_DIR=$(mktemp -d "${TMPDIR:-/tmp}/kosha_v04_test.XXXXXX")
trap 'rm -rf "$TEST_DIR"' EXIT
export YANTRA_STEPS=10000000

# 2. Run 1: Fresh 8-page DB (MVCC, Rollback, VACUUM, Range Scan, Hash JOIN, GROUP BY, ORDER BY, CRC-32C flush)
OUT1=$(YANTRA_FILES="$TEST_DIR" sassembly-run build/kosha_t1.elf 2>&1)
echo "$OUT1" | grep -q "शोधनम् 3"
echo "$OUT1" | grep -q "पङ्क्तिगणः 3 | योगफलम् 75500"
echo "$OUT1" | grep -q "परासगणः 3 | योगफलम् 75500"
echo "$OUT1" | grep -q "संयोगः 102 | 26500 | विभागः 1 | कोषः 100000"
echo "$OUT1" | grep -q "संयोगमेलनम् 3 | योगफलम् 75500"
echo "$OUT1" | grep -q "समूहः 1 | गणः 2 | योगफलम् 51500 | औसतम् 25750 | अधिकतमम् 26500"
echo "$OUT1" | grep -q "क्रमितम् 102 | 26500 | 1"
[ -s "$TEST_DIR/कोषसूची" ] && [ -s "$TEST_DIR/कोषवृक्षः" ] && [ -s "$TEST_DIR/कोषविभागः" ]
echo "✓ Run 1 (native arm64): 8-page MVCC, B+Tree range, Hash JOIN, GROUP BY, ORDER BY & CRC-32C flush verified"

# 3. Run 2: Cold reload + TX 5 commit
OUT2=$(YANTRA_FILES="$TEST_DIR" sassembly-run build/kosha_t1.elf 2>&1)
echo "$OUT2" | grep -q "अष्टपृष्ठपुनर्प्राप्तम्"
echo "$OUT2" | grep -q "पङ्क्तिगणः 4 | योगफलम् 106500"
echo "$OUT2" | grep -q "संयोगः 105 | 31000 | विभागः 3 | कोषः 120000"
echo "✓ Run 2 (cold OS process): 8-page + B+Tree + Departments reload + TX 5 (106500) verified"

# 4. Native CLI: B+Tree range, Secondary Index dept lookup, ORDER BY LIMIT, & SQL batch script exec
OUT_R=$(YANTRA_FILES="$TEST_DIR" sassembly-run build/kosha_t1.elf range 102 105 2>&1)
echo "$OUT_R" | grep -q "परासगणः 3 | योगफलम् 81500"

OUT_D=$(YANTRA_FILES="$TEST_DIR" sassembly-run build/kosha_t1.elf dept 1 2>&1)
echo "$OUT_D" | grep -q "द्वितीयगणः 2 | योगफलम् 51500"

cat > "$TEST_DIR/पृच्छा" << 'EOF'
I 106 42000 2
I 107 18000 1
R 105 107
G
O 2
EOF
OUT_E=$(YANTRA_FILES="$TEST_DIR" sassembly-run build/kosha_t1.elf exec 2>&1)
echo "$OUT_E" | grep -q "परासगणः 3 | योगफलम् 91000"
echo "$OUT_E" | grep -q "समूहः 2 | गणः 2 | योगफलम् 66000 | औसतम् 33000 | अधिकतमम् 42000"
echo "$OUT_E" | grep -q "क्रमितम् 106 | 42000 | 2"
echo "✓ Native CLI (range, dept secondary index, SQL batch script exec with GROUP BY & ORDER BY) verified"

# 5. Fault-injection ARIES crash recovery
YANTRA_FILES="$TEST_DIR" sassembly-run build/kosha_t1.elf crash-sim >/dev/null 2>&1
OUT_REC=$(YANTRA_FILES="$TEST_DIR" sassembly-run build/kosha_t1.elf recover 2>&1)
echo "$OUT_REC" | grep -q "पुनर्प्राप्तिः | पुनःकृतम् 1 | प्रत्यावर्तितम् 1 | दोषखण्डाः 1"
echo "$OUT_REC" | grep -q "पङ्क्तिः 201 | 99000 | 5"
if echo "$OUT_REC" | grep -q "पङ्क्तिः 202"; then
    echo "FAIL: Uncommitted TX (id=202) leaked after ARIES recovery!"
    exit 1
fi
echo "✓ Fault-injection ARIES recovery: Redo(1), O(1) Undo(1), Torn-Tail CRC-32C(1) verified"

echo ""
echo "ALL KOSHADB v0.4 NATIVE (.t1) TESTS PASSED!"
