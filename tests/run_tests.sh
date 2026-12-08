#!/bin/sh
# कोषDB (KoshaDB) — 100% Native Verification Suite (ZERO Python!)
set -e

ELF="build/kosha_db.elf"

# 1. Verify genuine 64-bit ELF64 header (7f 45 4c 46)
MAGIC=$(od -An -tx1 -N4 "$ELF" | tr -d ' \n')
if [ "$MAGIC" != "7f454c46" ]; then
  echo "FAIL: expected ELF64 magic 7f454c46, got $MAGIC" >&2
  exit 1
fi
echo "✓ ELF64 header verified ($MAGIC)"

# 2. Execute natively on yantra-run and capture stdout + stderr
OUT=$(yantra-run "$ELF" 2>&1)

echo "$OUT" | grep -q "halt: Finisher { value: 21845, status: Some(0) }"
echo "✓ Native RV64I execution exited cleanly (status 0)"

# 3. Verify rolled-back INSERT (999 / दोषयुक्त) is invisible & deleted 101 resurrected!
if echo "$OUT" | grep -q "दोषयुक्त"; then
  echo "FAIL: rolled-back INSERT leaked!" >&2
  exit 1
fi
echo "$OUT" | grep -q "101 | पाणिनि | 25000 | 1 | 1"
echo "✓ O(1) ROLLBACK hid aborted INSERT and resurrected deleted row 101"

# 4. Verify MVCC UPDATE created new tuple version with xmin=2
echo "$OUT" | grep -q "102 | आर्यभट | 26500 | 1 | 2"
echo "✓ MVCC copy-on-write UPDATE verified (102 -> 26500, xmin=2)"

# 5. Verify Aggregates (25000 + 26500 + 24000 = 75500 across 3 live rows after deleting 104)
echo "$OUT" | grep -q "COUNT: 3  |  SUM(मानम्१): 75500"
echo "✓ Native RV64I COUNT(*) and SUM(val1) aggregates verified"

# 6. Verify POSTGRES VACUUM reclaimed 3 dead tuples (old 102, aborted 999, deleted 104: 6 -> 3 slots)
echo "$OUT" | grep -q "Heap Slots: 6"
echo "$OUT" | grep -q "Reclaimed dead tuples: 3"
echo "$OUT" | grep -q "Heap Slots: 3"
echo "✓ VACUUM (शोधनम्) reclaimed 3 dead MVCC tuples (6 -> 3 slots)"

echo ""
echo "ALL KOSHADB NATIVE TESTS PASSED!"
