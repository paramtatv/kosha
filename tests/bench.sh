#!/bin/sh
# कोषDB (KoshaDB) v0.2 — Native Apple Silicon Mach-O Benchmark vs SQLite3 (ZERO Python!)
set -e

ELF="build/kosha_t1.elf"
SIZE_B=$(wc -c < "$ELF" | tr -d ' ')
LINES=$(wc -l < src/kosha.t1 | tr -d ' ')
TDIR="/tmp/kosha_v02_bench_$$"
trap 'rm -rf "$TDIR" /tmp/k_b_rss.txt /tmp/sq_b_rss.txt /tmp/sq_b.sql' EXIT
mkdir -p "$TDIR"

echo "=== कोषDB (KoshaDB) v0.2 Native Sassembly v1.2.1 (.t1) Benchmark ==="
echo "Host             : $(uname -sm)"
echo "Source           : ${LINES} lines (src/kosha.t1)"
echo "Stage 1 ELF64    : ${SIZE_B} bytes"

echo ""
echo "--- 1. Native Stage 1 Compile (sassembly-build) ---"
/usr/bin/time -p sassembly-build -o "$TDIR/bench.elf" src/kosha.t1 2>&1 | tail -n 3

# Ensure translated native Mach-O is cached and locate it
YANTRA_FILES="$TDIR" sassembly-run "$ELF" >/dev/null 2>&1
HASH=$(shasum -a 256 "$ELF" | awk '{print $1}')
NAT=$(find "${SASSEMBLY_NATIVE_CACHE:-$HOME/.cache/sassembly-native}/$HASH" -name 'image.native' | head -n 1)

if [ -n "$NAT" ]; then
  echo ""
  echo "--- 2. Translated Native Mach-O Binary (Direct Execution, Real SSD Persistence) ---"
  ls -lh "$NAT" | awk '{print "Native Mach-O    : " $5 " (" $9 ")"}'
  rm -f "$TDIR/कोषदत्तम्"
  /usr/bin/time -l env YANTRA_FILES="$TDIR" "$NAT" >/dev/null 2>/tmp/k_b_rss.txt
  grep -E 'real|maximum resident set size|peak memory footprint' /tmp/k_b_rss.txt
  echo "20 consecutive cold OS process runs (with SSD write per run):"
  /usr/bin/time -p sh -c "i=0; while [ \$i -lt 20 ]; do rm -f '$TDIR/कोषदत्तम्'; YANTRA_FILES='$TDIR' '$NAT' >/dev/null 2>&1; i=\$((i+1)); done" 2>&1
fi

if command -v sqlite3 >/dev/null 2>&1; then
  echo ""
  echo "--- 3. Local sqlite3 Disk-Backed (20 consecutive cold OS process runs) ---"
  cat > /tmp/sq_b.sql << 'SQL'
CREATE TABLE emp(id INT PRIMARY KEY, val1 INT, val2 INT);
BEGIN; INSERT INTO emp VALUES (101,25000,1),(102,22000,1),(103,24000,2),(104,19000,3); COMMIT;
BEGIN; UPDATE emp SET val1=26500 WHERE id=102; COMMIT;
BEGIN; INSERT INTO emp VALUES (999,50000,9); DELETE FROM emp WHERE id=101; ROLLBACK;
BEGIN; DELETE FROM emp WHERE id=104; COMMIT;
SELECT * FROM emp WHERE val1 >= 24000;
SELECT COUNT(*), SUM(val1) FROM emp;
VACUUM;
SQL
  rm -f "$TDIR/test.db"
  /usr/bin/time -l sqlite3 "$TDIR/test.db" < /tmp/sq_b.sql >/dev/null 2>/tmp/sq_b_rss.txt
  grep -E 'real|maximum resident set size|peak memory footprint' /tmp/sq_b_rss.txt
  /usr/bin/time -p sh -c "i=0; while [ \$i -lt 20 ]; do rm -f '$TDIR/test.db'; sqlite3 '$TDIR/test.db' < /tmp/sq_b.sql >/dev/null; i=\$((i+1)); done" 2>&1
fi
