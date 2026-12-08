#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."

echo "=== कोषDB (KoshaDB) v0.4 Native Sassembly v1.2.1 (.t1) Benchmark ==="
echo "Host             : $(uname -s) $(uname -m)"
echo "Source           : $(cat src/crc32c.t1 src/btree.t1 src/kosha.t1 | wc -l | tr -d ' ') lines (3 pure .t1 modules)"
echo "Stage 1 ELF64    : $(wc -c < build/kosha_t1.elf | tr -d ' ') bytes"

echo ""
echo "--- 1. Native Stage 1 3-Module Compile (sassembly-build) ---"
/usr/bin/time -p sassembly-build --entry कोषः मुख्यम् -o build/kosha_t1.elf src/crc32c.t1 src/btree.t1 src/kosha.t1 2>&1 | grep -E "^(real|user|sys)"

BENCH_DIR=$(mktemp -d "${TMPDIR:-/tmp}/kosha_v04_bench.XXXXXX")
trap 'rm -rf "$BENCH_DIR"' EXIT
export YANTRA_STEPS=10000000
YANTRA_FILES="$BENCH_DIR" sassembly-run build/kosha_t1.elf >/dev/null 2>&1

ELF_SHA=$(shasum -a 256 < build/kosha_t1.elf | cut -d' ' -f1)
NATIVE_BIN=$(ls -1 "$HOME/.cache/sassembly-native/$ELF_SHA"/*/image.native | head -n 1)

echo ""
echo "--- 2. KoshaDB v0.4 Native Mach-O arm64 (8-Page CRC-32C + B+Tree Range + Hash JOIN + GROUP BY + ORDER BY) ---"
echo "Native Mach-O    : $(du -h "$NATIVE_BIN" | cut -f1) ($NATIVE_BIN)"
rm -rf "$BENCH_DIR"/*
/usr/bin/time -l sh -c "YANTRA_FILES='$BENCH_DIR' '$NATIVE_BIN' >/dev/null 2>&1" 2>&1 | grep -E "real|maximum resident set size|peak memory footprint"

echo "20 consecutive cold OS process runs (8-page CRC-32C + B+Tree + JOIN + GROUP BY + SSD flush):"
/usr/bin/time -p sh -c '
  for i in $(seq 1 20); do
    rm -rf "'"$BENCH_DIR"'"/*
    YANTRA_FILES="'"$BENCH_DIR"'" "'"$NATIVE_BIN"'" >/dev/null 2>&1
  done
' 2>&1 | grep -E "^(real|user|sys)"

if command -v sqlite3 >/dev/null 2>&1; then
    echo ""
    echo "--- 3. Local sqlite3 Disk-Backed WAL Mode (Identical MVCC + JOIN + GROUP BY + ORDER BY) ---"
    SQL_FILE="$BENCH_DIR/bench.sql"
    cat > "$SQL_FILE" << 'EOF'
PRAGMA journal_mode=WAL;
CREATE TABLE depts (id INTEGER PRIMARY KEY, budget INT, cap INT);
INSERT INTO depts VALUES (1,100000,5),(2,80000,4),(3,120000,6),(5,150000,8),(7,90000,3);
CREATE TABLE t (id INTEGER PRIMARY KEY, val1 INT, val2 INT);
CREATE INDEX idx_dept ON t(val2);
BEGIN;
INSERT INTO t VALUES (101, 25000, 1), (102, 22000, 1), (103, 24000, 2), (104, 20000, 2);
COMMIT;
BEGIN;
UPDATE t SET val1 = 26500 WHERE id = 102;
COMMIT;
BEGIN;
INSERT INTO t VALUES (999, 99999, 9);
DELETE FROM t WHERE id = 103;
ROLLBACK;
BEGIN;
DELETE FROM t WHERE id = 104;
COMMIT;
VACUUM;
SELECT id, val1, val2 FROM t WHERE id BETWEEN 101 AND 103;
SELECT t.id, t.val1, d.id, d.budget FROM t JOIN depts d ON t.val2 = d.id;
SELECT val2, COUNT(*), SUM(val1), AVG(val1), MAX(val1) FROM t GROUP BY val2;
SELECT id, val1, val2 FROM t ORDER BY val1 DESC LIMIT 2;
EOF
    rm -f "$BENCH_DIR/s.db"*
    /usr/bin/time -l sqlite3 "$BENCH_DIR/s.db" < "$SQL_FILE" >/dev/null 2> "$BENCH_DIR/sq.err"
    grep -E "real|maximum resident set size|peak memory footprint" "$BENCH_DIR/sq.err"
    /usr/bin/time -p sh -c '
      for i in $(seq 1 20); do
        rm -f "'"$BENCH_DIR"'/s.db"*
        sqlite3 "'"$BENCH_DIR"'/s.db" < "'"$SQL_FILE"'" >/dev/null
      done
    ' 2>&1 | grep -E "^(real|user|sys)"
fi
