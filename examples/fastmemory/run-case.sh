#!/usr/bin/env bash
# run-case.sh NAME [search query ...]
# FastMemory (ATF -> topology JSON + SearchMemory timings) -> KoshaDB (fresh data dir) -> cases/NAME.queries.sql
#
# Needs: fm-build built (cargo build --release in fm-build/), this KoshaDB repository built (make build), psql 17. Queries may name vertices as {{F_x}}; they are replaced by KoshaDB vertex ids.
set -euo pipefail
cd "$(dirname "$0")"
NAME=$1; shift
KOSHA=${KOSHA:-$(cd ../.. && pwd)}   # this repository; build it first with `make build`
PORT=${PORT:-55432}
OUT=cases/out; mkdir -p "$OUT"
CONN="host=127.0.0.1 port=$PORT user=${KUSER:-$USER} dbname=kosha sslmode=disable"

fm-build/target/release/fm-build "cases/$NAME.atf.md" "$OUT/$NAME.output.json" "$@" > "$OUT/$NAME.search.tsv"
python3 loader/fm2kosha.py "$OUT/$NAME.output.json" --base 1000 --ids-out "$OUT/$NAME.ids.json" > "$OUT/$NAME.sql" 2> "$OUT/$NAME.loader.txt"
cat "$OUT/$NAME.loader.txt"

DATA=$(mktemp -d "${TMPDIR:-/tmp}/kosha-$NAME.XXXX")
"$KOSHA/scripts/kosha-serve" --data "$DATA" --port "$PORT" --loop > "$OUT/$NAME.server.log" 2>&1 &
SRV=$!
trap 'pkill -P $SRV 2>/dev/null || true; kill $SRV 2>/dev/null || true' EXIT

psqlr() { for i in $(seq 1 20); do if out=$(psql -X "$CONN" "$@" 2>&1); then echo "$out"; return 0; fi
          case "$out" in *"Connection refused"*) sleep 0.5;; *) echo "$out"; return 1;; esac; done; echo "$out"; }

t0=$(python3 -c 'import time; print(time.time())')
psqlr -q -f "$OUT/$NAME.sql" > "$OUT/$NAME.load.log" 2>&1
python3 -c "import time; print('load wall s %.2f' % (time.time() - $t0))" | tee "$OUT/$NAME.load.time"
echo "load errors: $(grep -ci error "$OUT/$NAME.load.log" || true)"

if [ -f "cases/$NAME.queries.sql" ]; then
  python3 - "$OUT/$NAME.ids.json" "cases/$NAME.queries.sql" > "$OUT/$NAME.queries.resolved.sql" <<'EOF'
import json, re, sys
ids = json.load(open(sys.argv[1]))
print("\\timing on")
print(re.sub(r"\{\{([^}]+)\}\}", lambda m: str(ids[m.group(1)]), open(sys.argv[2]).read()))
EOF
  psqlr -f "$OUT/$NAME.queries.resolved.sql" > "$OUT/$NAME.queries.txt" 2>&1 || true
  python3 - "$OUT/$NAME.ids.json" "$OUT/$NAME.queries.txt" > "$OUT/$NAME.queries.named.txt" <<'EOF'
import json, re, sys
names = {v: k for k, v in json.load(open(sys.argv[1])).items()}
t = open(sys.argv[2]).read()
t = re.sub(r"\b(1\d{3})\b", lambda m: names.get(int(m.group(1)), m.group(1)), t)
print(t)
EOF
  echo "queries: $OUT/$NAME.queries.named.txt"
fi
