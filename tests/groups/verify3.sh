# Test group "verify3" (v0.9.9; sourced from tests/run_tests.sh; uses TEST_DIR and PG_BIN; TCP ports 18790-18799).
# 1. A row page that fails its own check (format word or CRC-32C) in a directory WITHOUT a key. Up to v0.9.8
#    the CLI and the server took such a page for an empty one: 368 of 6,000 rows disappeared from every
#    answer without a word, and the next INSERT that landed on that page wrote it again with one row.
#    Now the CLI says so and writes nothing; the server answers FATAL XX001, closes the socket and writes
#    nothing - at login, and also between two statements of one session (lazy loading reads the page late).
# 2. tools/tls/gen.py still reproduces src/tls13.t1 (it did not in v0.9.8: the keep-alive record type 250
#    had been added to the module only, so tools/tls/run_tests.sh failed its first check).

V3_DIR="$TEST_DIR/verify3"
mkdir -p "$V3_DIR"
# v0.9.23: the CLI puts 93 or 94 of the 6,000 rows on each page; 5999 is on page 47 (3,800 octets)
V3_PAGE="कोषपृष्ठम्४७"
v3_cli() { local d="$1"; shift; YANTRA_STEPS=8000000000 YANTRA_FILES="$d" sassembly-run build/kosha_t1.elf "$@" 2>&1; }
v3_flip() { python3 -c "
import sys
p = sys.argv[1]
b = bytearray(open(p, 'rb').read())
b[2000] ^= 1
open(p, 'wb').write(bytes(b))" "$1"; }
v3_sums() { (cd "$1" && find . -type f ! -name pg.log -print0 | sort -z | xargs -0 shasum) | shasum | cut -d' ' -f1; }
v3_serve() {  # v3_serve DIR SCRIPT OUT: one direct server session driven by tools/proto/ext_client.py
    : > "$V3_DIR/srv.err"
    YANTRA_STEPS=4000000000 yantra-run --files "$1" --record-events "$V3_DIR/srv.log" --listen "127.0.0.1:18790" build/kosha_pg.elf > /dev/null 2> "$V3_DIR/srv.err" &
    V3_PID=$!
    for _ in $(seq 1 200); do grep -q "socket: listening" "$V3_DIR/srv.err" 2>/dev/null && break; sleep 0.05; done
    python3 tools/proto/ext_client.py 127.0.0.1 18790 "$2" > "$3" 2>&1 || true
    wait "$V3_PID" || true
}

# 1a. CLI: the damaged page is reported and nothing is written over it
mkdir -p "$V3_DIR/cli"
v3_cli "$V3_DIR/cli" bench-ops 6000 > /dev/null
v3_flip "$V3_DIR/cli/$V3_PAGE"
V3_SUM=$(v3_sums "$V3_DIR/cli")
v3_cli "$V3_DIR/cli" insert 7001 1 1 > "$V3_DIR/cli.out"
grep -q "गुप्तदोषः | 6 | कोषपृष्ठम्" "$V3_DIR/cli.out"
if grep -q "निवेशःसफलः" "$V3_DIR/cli.out"; then false; fi
[ "$(v3_sums "$V3_DIR/cli")" = "$V3_SUM" ]

# 1b. server, page damaged before the session: FATAL XX001 at login, nothing written
mkdir -p "$V3_DIR/srv"
v3_cli "$V3_DIR/srv" bench-ops 6000 > /dev/null
v3_flip "$V3_DIR/srv/$V3_PAGE"
V3_SUM=$(v3_sums "$V3_DIR/srv")
printf 'Q INSERT INTO t VALUES (7001, 1, 1);\nQ SELECT COUNT(*) FROM t;\n' > "$V3_DIR/s1.txt"
v3_serve "$V3_DIR/srv" "$V3_DIR/s1.txt" "$V3_DIR/s1.out"
grep -q "^err XX001 " "$V3_DIR/s1.out"
grep -qx "closed" "$V3_DIR/s1.out"
[ "$(grep -c "^row\|^tag" "$V3_DIR/s1.out" || true)" -eq 0 ]
[ "$(v3_sums "$V3_DIR/srv")" = "$V3_SUM" ]

# 1c. server, page damaged BETWEEN two statements of one session. The session before wrote the page
#     summary, so this one leaves page 47 on disk until a statement needs it.
mkdir -p "$V3_DIR/mid"
v3_cli "$V3_DIR/mid" bench-ops 6000 > /dev/null
printf 'Q SELECT * FROM t WHERE id = 1;\n' > "$V3_DIR/warm.txt"
v3_serve "$V3_DIR/mid" "$V3_DIR/warm.txt" "$V3_DIR/warm.out"
grep -qx "row 1|10015|2" "$V3_DIR/warm.out"
[ -s "$V3_DIR/mid/कोषपृष्ठसार" ]
# v0.9.21: the write is an UPDATE of a row on page 47 (5999); a new row such as 7001 now goes to page id mod 64
# and would be written without reading page 47
printf 'Q SELECT * FROM t WHERE id = 1;\nW 3\nQ UPDATE t SET val1 = 1 WHERE id = 5999;\nQ SELECT COUNT(*) FROM t;\n' > "$V3_DIR/s2.txt"
: > "$V3_DIR/mid.err"
YANTRA_STEPS=4000000000 yantra-run --files "$V3_DIR/mid" --record-events "$V3_DIR/srv.log" --listen "127.0.0.1:18791" build/kosha_pg.elf > /dev/null 2> "$V3_DIR/mid.err" &
V3_PID=$!
for _ in $(seq 1 200); do grep -q "socket: listening" "$V3_DIR/mid.err" 2>/dev/null && break; sleep 0.05; done
python3 tools/proto/ext_client.py 127.0.0.1 18791 "$V3_DIR/s2.txt" > "$V3_DIR/s2.out" 2>&1 &
V3_CPID=$!
sleep 1.5
v3_flip "$V3_DIR/mid/$V3_PAGE"
V3_SUM=$(v3_sums "$V3_DIR/mid")
V3_T0=$(date +%s)
wait "$V3_CPID" || true
wait "$V3_PID" || true
V3_T1=$(date +%s)
grep -qx "row 1|10015|2" "$V3_DIR/s2.out"
grep -q "^err XX001 " "$V3_DIR/s2.out"
grep -qx "closed" "$V3_DIR/s2.out"
[ "$((V3_T1 - V3_T0))" -le 10 ]
if grep -q "^row 5632\|^row 5633" "$V3_DIR/s2.out"; then false; fi
[ "$(v3_sums "$V3_DIR/mid")" = "$V3_SUM" ]

# 2. the TLS generator reproduces the module
python3 tools/tls/gen.py --check src/tls13.t1

echo "✓ Test 55 (verify3): a damaged row page without a key is refused by the CLI and the server (FATAL XX001 at login and between two statements, socket closed, nothing written), tools/tls/gen.py reproduces src/tls13.t1"
