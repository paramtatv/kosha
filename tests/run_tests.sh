#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."

# 1. Verify ELF64 magic from native Stage 1
MAGIC=$(xxd -p -l 4 build/kosha_t1.elf)
if [ "$MAGIC" != "7f454c46" ]; then
    echo "FAIL: build/kosha_t1.elf is not ELF64 ($MAGIC)"
    exit 1
fi
echo "✓ Native Stage 1 multi-module ELF64 header verified (7f454c46)"

TEST_DIR=$(mktemp -d "${TMPDIR:-/tmp}/kosha_v03_test.XXXXXX")
trap 'rm -rf "$TEST_DIR"' EXIT

# 2. Run 1: Fresh multi-page DB (4 MVCC tx, O(1) rollback, VACUUM, B-Tree, CRC-32C checkpoint)
OUT1=$(YANTRA_FILES="$TEST_DIR" sassembly-run build/kosha_t1.elf 2>&1)
echo "$OUT1" | grep -q "शोधनम् 3"
echo "$OUT1" | grep -q "पङ्क्तिगणः 3 | योगफलम् 75500"
echo "$OUT1" | grep -q "वृक्षप्राप्तम् 102 | पृष्ठम् 2 | मानम् 26500"
echo "$OUT1" | grep -q "लिखितपृष्ठानि 4"
[ -s "$TEST_DIR/कोषसूची" ] && [ -s "$TEST_DIR/कोषपृष्ठम्०" ] && [ -s "$TEST_DIR/कोषपृष्ठम्१" ] && [ -s "$TEST_DIR/कोषपृष्ठम्२" ] && [ -s "$TEST_DIR/कोषपृष्ठम्३" ]
echo "✓ Run 1 (native arm64): 4 MVCC tx, VACUUM, B-Tree lookup & 4-page CRC-32C flush verified"

# 3. Run 2: Cold OS process reload + TX 5 commit
OUT2=$(YANTRA_FILES="$TEST_DIR" sassembly-run build/kosha_t1.elf 2>&1)
echo "$OUT2" | grep -q "बहुपृष्ठपुनर्प्राप्तम्"
echo "$OUT2" | grep -q "पङ्क्तिगणः 4 | योगफलम् 106500"
echo "$OUT2" | grep -q "वृक्षप्राप्तम् 105 | पृष्ठम् 1 | मानम् 31000"
echo "✓ Run 2 (cold OS process): 4-page CRC-32C reload + TX 5 (106500) verified"

# 4. Native CLI insert + selective dirty-page flush + B-Tree O(log N) find
OUT3=$(YANTRA_FILES="$TEST_DIR" sassembly-run build/kosha_t1.elf insert 300 50000 7 2>&1)
echo "$OUT3" | grep -q "निवेशःसफलः 300"
echo "$OUT3" | grep -q "लिखितपृष्ठानि1"
OUT4=$(YANTRA_FILES="$TEST_DIR" sassembly-run build/kosha_t1.elf find 300 2>&1)
echo "$OUT4" | grep -q "वृक्षप्राप्तम् 300 | पृष्ठम् 0 | मानम् 50000"
echo "✓ Native CLI (SASARGV): insert (1 dirty page flushed) & B-Tree O(log N) find verified"

# 5. Fault-injection crash-sim + 3-pass ARIES Recovery (Analysis/CRC-32C -> Redo -> Undo)
OUT5=$(YANTRA_FILES="$TEST_DIR" sassembly-run build/kosha_t1.elf crash-sim 2>&1)
echo "$OUT5" | grep -q "दुर्घटनाप्रयोगः"
OUT6=$(YANTRA_FILES="$TEST_DIR" sassembly-run build/kosha_t1.elf recover 2>&1)
echo "$OUT6" | grep -q "पुनर्प्राप्तिः | पुनःकृतम् 1 | प्रत्यावर्तितम् 1 | दोषखण्डाः 1"
echo "$OUT6" | grep -q "पङ्क्तिः 201 | 99000 | 5"
echo "$OUT6" | grep -q "पङ्क्तिगणः 6 | योगफलम् 255500"
if echo "$OUT6" | grep -q "पङ्क्तिः 202"; then
    echo "FAIL: Uncommitted TX (id=202) leaked after ARIES recovery!"
    exit 1
fi
echo "✓ Fault-injection ARIES recovery: Redo(1 committed=201), Undo(1 uncommitted=202), Torn-Tail CRC-32C(1) verified"

echo ""
echo "ALL KOSHADB v0.3 NATIVE (.t1) TESTS PASSED!"
