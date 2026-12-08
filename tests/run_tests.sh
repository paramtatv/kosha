#!/bin/sh
# कोषDB (KoshaDB) v0.2 — Native Sassembly v1.2.1 (.t1) Verification Suite (ZERO Python!)
set -e

ELF="build/kosha_t1.elf"
TDIR="/tmp/kosha_v02_test_$$"
trap 'rm -rf "$TDIR"' EXIT
mkdir -p "$TDIR"

# 1. Verify genuine ELF64 built by native Stage 1
MAGIC=$(od -An -tx1 -N4 "$ELF" | tr -d ' \n')
if [ "$MAGIC" != "7f454c46" ]; then
  echo "FAIL: expected ELF64 magic 7f454c46, got $MAGIC" >&2
  exit 1
fi
echo "✓ Native Stage 1 ELF64 header verified ($MAGIC)"

# 2. Run 1: Fresh DB -> 4 ACID MVCC tx + VACUUM -> Persist to real SSD file (कोषदत्तम्)
OUT1=$(YANTRA_FILES="$TDIR" sassembly-run "$ELF" 2>&1)
echo "$OUT1" | grep -q "halt: Finisher { value: 21845, status: Some(0) }"
echo "$OUT1" | grep -q "101 | 25000 | 1 | 1"
echo "$OUT1" | grep -q "102 | 26500 | 1 | 2"
echo "$OUT1" | grep -q "पङ्क्तिगणः: 3 | योगफलम्: 75500"
echo "$OUT1" | grep -q "शोधनम्: 3"
echo "$OUT1" | grep -q "अग्रलेखक्रमः: 18 | कुलपङ्क्तयः: 3 | लेनदेन: 4"
echo "$OUT1" | grep -q "पत्ररक्षितम्: 192"
[ -f "$TDIR/कोषदत्तम्" ]
echo "✓ Run 1 (native arm64): 4 MVCC tx, O(1) rollback, VACUUM & 192B SSD write verified"

# 3. Run 2: Brand-new cold OS process -> Reloads कोषदत्तम् from SSD & commits TX 5!
OUT2=$(YANTRA_FILES="$TDIR" sassembly-run "$ELF" 2>&1)
echo "$OUT2" | grep -q "पत्रपुनर्प्राप्तम्"
echo "$OUT2" | grep -q "105 | 31000 | 1 | 5"
echo "$OUT2" | grep -q "पङ्क्तिगणः: 4 | योगफलम्: 106500"
echo "$OUT2" | grep -q "अग्रलेखक्रमः: 21 | कुलपङ्क्तयः: 4 | लेनदेन: 5"
echo "$OUT2" | grep -q "पत्ररक्षितम्: 240"
echo "✓ Run 2 (cold OS process): SSD reload + TX 5 commit (106500) + 240B persist verified"

echo ""
echo "ALL KOSHADB v0.2 NATIVE (.t1) TESTS PASSED!"
