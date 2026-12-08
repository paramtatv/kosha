#!/bin/sh
# कोषDB (KoshaDB) — Native OS Process Benchmark (ZERO Python!)
set -e

ELF="build/kosha_db.elf"
FULL_SAS="build/kosha_db_full.sas"
SIZE_B=$(wc -c < "$ELF" | tr -d ' ')
LINES=$(wc -l < "$FULL_SAS" | tr -d ' ')

echo "=== कोषDB (KoshaDB) Native ARM64 Benchmark ==="
echo "Host             : $(uname -sm)"
echo "Engine Source    : ${LINES} lines (100% pure .sas)"
echo "ELF64 Binary Size: ${SIZE_B} bytes"

echo ""
echo "--- 1. Native sadhana full compile (1 run) ---"
/usr/bin/time -p sadhana "$FULL_SAS" /tmp/kosha_bench.elf 2>&1 | tail -n 4
rm -f /tmp/kosha_bench.elf

echo ""
echo "--- 2. Native yantra-run FULL COLD OS PROCESS (1 run with RSS) ---"
/usr/bin/time -l yantra-run "$ELF" >/dev/null 2>/tmp/kosha_rss.txt
grep -E 'real|maximum resident set size|peak memory footprint|instructions retired' /tmp/kosha_rss.txt
rm -f /tmp/kosha_rss.txt

echo ""
echo "--- 3. Native yantra-run 20 consecutive cold OS process runs ---"
/usr/bin/time -p sh -c 'i=0; while [ $i -lt 20 ]; do yantra-run build/kosha_db.elf >/dev/null 2>&1; i=$((i+1)); done' 2>&1

if command -v sqlite3 >/dev/null 2>&1; then
  echo ""
  echo "--- 4. Local sqlite3 20 consecutive cold OS process runs (same 4-tx workload) ---"
  cat > /tmp/kosha_sqlite.sql << 'SQL'
CREATE TABLE emp(id INT PRIMARY KEY, val1 INT, val2 INT, name TEXT);
BEGIN;
INSERT INTO emp VALUES (101,25000,1,'पाणिनि'),(102,22000,1,'आर्यभट'),(103,24000,2,'लीलावती'),(104,19000,3,'चरक');
COMMIT;
BEGIN; UPDATE emp SET val1=26500 WHERE id=102; COMMIT;
BEGIN; INSERT INTO emp VALUES (999,50000,9,'दोषयुक्त'); DELETE FROM emp WHERE id=101; ROLLBACK;
BEGIN; DELETE FROM emp WHERE id=104; COMMIT;
SELECT * FROM emp WHERE val1 >= 24000;
SELECT COUNT(*), SUM(val1) FROM emp;
VACUUM;
SQL
  /usr/bin/time -l sqlite3 :memory: < /tmp/kosha_sqlite.sql >/dev/null 2>/tmp/sqlite_rss.txt
  grep -E 'real|maximum resident set size|peak memory footprint' /tmp/sqlite_rss.txt
  /usr/bin/time -p sh -c 'i=0; while [ $i -lt 20 ]; do sqlite3 :memory: < /tmp/kosha_sqlite.sql >/dev/null; i=$((i+1)); done' 2>&1
  rm -f /tmp/kosha_sqlite.sql /tmp/sqlite_rss.txt
fi
