#!/usr/bin/env bash
# run-case.sh NAME [search query ...]
# FastMemory (ATF -> topology JSON + SearchMemory timings) -> KoshaDB (fresh data dir) -> cases/NAME.queries.sql
#
# Needs: fm-build built (cargo build --release in fm-build/), this KoshaDB repository built (make build), psql 17. No Python. Queries may name vertices as {{F_x}}; they are replaced by KoshaDB vertex ids.
set -euo pipefail
cd "$(dirname "$0")"
NAME=$1; shift
KOSHA=${KOSHA:-$(cd ../.. && pwd)}   # this repository; build it first with `make build`
PORT=${PORT:-55432}
OUT=cases/out; mkdir -p "$OUT"
CONN="host=127.0.0.1 port=$PORT user=${KUSER:-$USER} dbname=kosha sslmode=disable"

FMB=fm-build/target/release/fm-build
"$FMB" graph "cases/$NAME.atf.md" "$OUT/$NAME.output.json" "$@" > "$OUT/$NAME.search.tsv"
"$FMB" sql "$OUT/$NAME.output.json" "$OUT/$NAME.sql" "$OUT/$NAME.ids.json" --base 1000 2> "$OUT/$NAME.loader.txt"
cat "$OUT/$NAME.loader.txt"

DATA=$(mktemp -d "${TMPDIR:-/tmp}/kosha-$NAME.XXXX")
"$KOSHA/scripts/kosha-serve" --data "$DATA" --port "$PORT" --loop > "$OUT/$NAME.server.log" 2>&1 &
SRV=$!
trap 'pkill -P $SRV 2>/dev/null || true; kill $SRV 2>/dev/null || true' EXIT

psqlr() { for i in $(seq 1 20); do if out=$(psql -X "$CONN" "$@" 2>&1); then echo "$out"; return 0; fi
          case "$out" in *"Connection refused"*) sleep 0.5;; *) echo "$out"; return 1;; esac; done; echo "$out"; }

# time the load with /usr/bin/time (no Python); retry while the server is (re)starting its session
for i in $(seq 1 20); do
  /usr/bin/time -p psql -X "$CONN" -q -f "$OUT/$NAME.sql" > "$OUT/$NAME.load.log" 2> "$OUT/$NAME.load.err" || true
  grep -q "Connection refused" "$OUT/$NAME.load.err" || break
  sleep 0.5
done
cat "$OUT/$NAME.load.err" >> "$OUT/$NAME.load.log"
awk '/^real/ { printf "load wall s %.2f\n", $2 }' "$OUT/$NAME.load.err" | tee "$OUT/$NAME.load.time"
echo "load errors: $(grep -ci error "$OUT/$NAME.load.log" || true)"

if [ -f "cases/$NAME.queries.sql" ]; then
  "$FMB" resolve "$OUT/$NAME.ids.json" "cases/$NAME.queries.sql" > "$OUT/$NAME.queries.resolved.sql"
  psqlr -f "$OUT/$NAME.queries.resolved.sql" > "$OUT/$NAME.queries.txt" 2>&1 || true
  "$FMB" name "$OUT/$NAME.ids.json" "$OUT/$NAME.queries.txt" > "$OUT/$NAME.queries.named.txt"
  echo "queries: $OUT/$NAME.queries.named.txt"
fi
