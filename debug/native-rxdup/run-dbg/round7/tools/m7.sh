#!/bin/bash
# manifest5.sh RUNS MODE COPY: the manifest step with release parts only (this branch's scripts/kosha-front and
# build/kosha_pg.elf), --session-log-dir kept; failures copied to $WORK/relCOPY.failN. PG_BIN: PostgreSQL 17 client tools.
K=~/SassemblyDemo/kosha_work/a6dbg; WORK=${WORK:-$PWD}; R=$WORK/rel${3:-0}; P=${PG_BIN:-/opt/homebrew/opt/postgresql@17/bin}; ARM=$4; BLK=$5
MODE=${2:-auto}
for i in $(seq 1 $1); do
    rm -rf "$R"; mkdir -p "$R/data" "$R/logs"
    cd $K; tar -C "$R/data" -xzf tests/fixtures/rows8_4060_v0922.tgz
    seq 100001 101500 | sed 's/.*/INSERT INTO t VALUES (&, 1, 1);/' > "$R/ins.sql"
    printf '%s\n' '\set a random(1, 950)' '\set b :a + random(1, 50)' '\set d random(1, 5000)' 'BEGIN;' 'UPDATE t SET val1 = :d WHERE id = :a;' 'SELECT * FROM t WHERE id = :a;' 'UPDATE t SET val1 = :d WHERE id = :b;' 'COMMIT;' > "$R/upd.sql"
    $WORK/../kosha-front --verbose --listen 127.0.0.1:$((19980 + ${3:-0})) --sessions 8 --data "$R/data" --native $MODE --pg-elf $K/build/kosha_pg.elf --session-log-dir "$R/logs" > /dev/null 2> "$R/front.err" &
    F=$!
    for _ in $(seq 1 200); do grep -q "kosha-front: listening" "$R/front.err" && break; sleep 0.05; done
    $P/pgbench -h 127.0.0.1 -p $((19980 + ${3:-0})) -U x -n -c 1 -j 1 -t 1 -f "$R/ins.sql" kosha > "$R/ins.out" 2>&1 &
    I=$!
    $P/pgbench -h 127.0.0.1 -p $((19980 + ${3:-0})) -U x -n -c 7 -j 7 -t 300 --failures-detailed -f "$R/upd.sql" kosha > "$R/upd.out" 2>&1
    wait $I
    kill $F; wait $F 2>/dev/null
    for f in "$R"/logs/session.*.err; do printf "%s b%s copy%s run%s %s: %s\n" "$ARM" "$BLK" "${3:-0}" "$i" "$(basename $f .err)" "$(grep -a "^rxaudit: nexts=" $f || echo "(no rxaudit line)")"; grep -aq "^rxaudit: nexts=" $f || { mkdir -p "$WORK/noline"; cp $f "$WORK/noline/$ARM.b$BLK.copy${3:-0}.run$i.$(basename $f)"; cp "$R/front.err" "$WORK/noline/$ARM.b$BLK.copy${3:-0}.run$i.front.err"; }; done >> "$WORK/audit-lines.txt"
    n=$(sed -n 's/^number of transactions actually processed: \([0-9/]*\).*/\1/p' "$R/upd.out")
    echo "$ARM b$BLK copy${3:-0} run $i: $n"
    if [ "$n" != "2100/2100" ]; then grep -E "aborted" "$R/upd.out"; cp -R "$R" "$WORK/fail.$ARM.b$BLK.copy${3:-0}.run$i"; fi
done
