# Test group "tls3" (v0.9.9): TLS passed through the front end to server processes that take turns
# (kosha-serve --front .. --engine-tls --sessions N), and a CA with name constraints.
# Sourced by tests/run_tests.sh; uses TEST_DIR and PG_BIN. Ports 18380-18399.
if [ -n "$PG_BIN" ] && command -v openssl >/dev/null 2>&1; then
    T3_D="$TEST_DIR/tls3_data"
    T3_C="$TEST_DIR/tls3_certs"
    mkdir -p "$T3_D" "$T3_C"
    t3_cert() {  # name cn issuer-name|- [extension line ...]   (ECDSA P-256 keys)
        local name="$1" cn="$2" issuer="$3"; shift 3
        printf '%s\n' "$@" > "$T3_C/$name.ext"
        openssl req -new -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -subj "/CN=$cn" -keyout "$T3_C/$name.key" -out "$T3_C/$name.csr" 2>/dev/null
        if [ "$issuer" = "-" ]; then
            openssl x509 -req -sha256 -in "$T3_C/$name.csr" -signkey "$T3_C/$name.key" -days 30 -extfile "$T3_C/$name.ext" -out "$T3_C/$name.pem" 2>/dev/null
        else
            openssl x509 -req -sha256 -in "$T3_C/$name.csr" -CA "$T3_C/$issuer.pem" -CAkey "$T3_C/$issuer.key" -CAcreateserial -days 30 -extfile "$T3_C/$name.ext" -out "$T3_C/$name.pem" 2>/dev/null
        fi
        chmod 600 "$T3_C/$name.key"
    }
    T3_CAX=("basicConstraints=critical,CA:TRUE" "keyUsage=critical,keyCertSign,cRLSign")
    t3_cert srvca "kosha server CA" - "${T3_CAX[@]}"
    t3_cert srv localhost srvca "subjectAltName=DNS:localhost,IP:127.0.0.1"
    t3_cert root "kosha client root" - "${T3_CAX[@]}"
    t3_cert client tls3root root "extendedKeyUsage=clientAuth"
    t3_cert ncca "kosha constrained CA" root "${T3_CAX[@]}" "nameConstraints=critical,permitted;DNS:example.com"
    t3_cert ncclient tls3root ncca "extendedKeyUsage=clientAuth"
    cat "$T3_C/ncclient.pem" "$T3_C/ncca.pem" > "$T3_C/ncclient.chain.pem"
    t3_cli() { YANTRA_STEPS=1000000000 YANTRA_FILES="$T3_D" sassembly-run build/kosha_t1.elf "$@" 2>/dev/null; }
    YANTRA_STEPS=20000000 YANTRA_FILES="$T3_D" sassembly-run build/kosha_t1.elf >/dev/null 2>&1
    head -c 64 /dev/urandom > "$T3_D/.entropy"
    t3_cli auth-init tls3root 'Tls3-Root-9' 64 >/dev/null
    t3_cli auth-proxy-init "$(head -c 32 /dev/urandom | xxd -p -c 64)" >/dev/null
    t3_up() {  # server-port front-port [kosha-serve args]; leaves T3_PID
        local sport="$1" fport="$2"; shift 2
        : > "$TEST_DIR/tls3.err"
        scripts/kosha-serve --data "$T3_D" --port "$sport" --front "127.0.0.1:$fport" --engine-tls \
            --tls-cert "$T3_C/srv.pem" --tls-key "$T3_C/srv.key" --sessions 3 "$@" > "$TEST_DIR/tls3.out" 2> "$TEST_DIR/tls3.err" &
        T3_PID=$!
        for _ in $(seq 1 600); do grep -q "kosha-front: listening" "$TEST_DIR/tls3.err" 2>/dev/null && break; sleep 0.05; done
        sleep 0.15
    }
    t3_down() { kill "$T3_PID" 2>/dev/null || true; wait "$T3_PID" 2>/dev/null || true; }
    t3_conn() { echo "host=localhost hostaddr=127.0.0.1 port=$1 user=tls3root dbname=kosha sslmode=verify-full sslrootcert=$T3_C/srvca.pem $2"; }
    t3_q() {  # port extra-conninfo sql
        PGPASSWORD='Tls3-Root-9' PGCONNECT_TIMEOUT=120 "$PG_BIN/psql" "$(t3_conn "$1" "$2")" -Atc "$3" 2>&1 || true
    }

    # 1. kosha-serve no longer refuses --engine-tls with --sessions; the front end says how turns are taken
    t3_up 18380 18381 --sign-address --tls-client-ca "$T3_C/root.pem"
    grep -q "up to 3 sessions at once" "$TEST_DIR/tls3.out"
    grep -q "TLS passed through to the server" "$TEST_DIR/tls3.err"
    grep -q "TLS passed through: every request takes the turn alone" "$TEST_DIR/tls3.err"
    # 2. psql with channel binding (the server process ends TLS), with a client certificate, and plain text refused
    [ "$(t3_q 18381 "channel_binding=require" "SELECT 301;")" = "301" ]
    t3_q 18381 "" "\\conninfo" | grep -q "SSL connection (protocol: TLSv1.3"
    [ "$(t3_q 18381 "sslcert=$T3_C/client.pem sslkey=$T3_C/client.key" "SELECT 302;")" = "302" ]
    t3_q 18381 "sslmode=disable" "SELECT 303;" | grep -q "use sslmode=require"
    # 3. a row written in one session is read in the next (the front end's 'r' reaches the server process in a
    #    record of type 251); a reader waits for a transaction that holds the turn, then sees its row
    [ "$(t3_q 18381 "" "INSERT INTO t VALUES (7301, 31, 1);")" = "INSERT 0 1" ]
    [ "$(t3_q 18381 "" "SELECT val1 FROM t WHERE id = 7301;")" = "31" ]
    printf 'BEGIN;\nINSERT INTO t VALUES (7302, 32, 1);\n\\! touch %s\n\\! sleep 3\nCOMMIT;\n' "$TEST_DIR/tls3_go" > "$TEST_DIR/tls3_tx.sql"
    PGPASSWORD='Tls3-Root-9' "$PG_BIN/psql" "$(t3_conn 18381 "")" -At -f "$TEST_DIR/tls3_tx.sql" > "$TEST_DIR/tls3_tx.out" 2>&1 &
    T3_TX=$!
    for _ in $(seq 1 600); do [ -e "$TEST_DIR/tls3_go" ] && break; sleep 0.05; done
    [ "$(t3_q 18381 "" "SELECT val1 FROM t WHERE id = 7302;")" = "32" ]
    wait "$T3_TX"
    grep -q "^COMMIT" "$TEST_DIR/tls3_tx.out"
    # 4. pgbench, 3 clients over TLS in all three protocol modes; every transaction ran ITS statements
    if [ -x "$PG_BIN/pgbench" ]; then
        printf '\\set k :client_id * 1000 + 30000 + :scale\nBEGIN;\nINSERT INTO t VALUES (:k, 11, 9);\nUPDATE t SET val1 = :k WHERE id = :k;\nSELECT * FROM t WHERE id = :k;\nCOMMIT;\n' > "$TEST_DIR/tls3_pgb.sql"
        T3_SCALE=0
        for mode in simple extended prepared; do
            T3_SCALE=$((T3_SCALE + 1))
            PGPASSWORD='Tls3-Root-9' PGSSLMODE=require "$PG_BIN/pgbench" -h 127.0.0.1 -p 18381 -U tls3root -n -c 3 -j 3 -t 1 -s "$T3_SCALE" -M "$mode" -f "$TEST_DIR/tls3_pgb.sql" kosha > "$TEST_DIR/tls3_pgb.out" 2>&1
            grep -q "number of transactions actually processed: 3/3" "$TEST_DIR/tls3_pgb.out"
            grep -q "number of failed transactions: 0 " "$TEST_DIR/tls3_pgb.out"
        done
        [ "$(t3_q 18381 "" "SELECT COUNT(*), SUM(val1) FROM t WHERE id BETWEEN 30000 AND 32999;")" = "9|279018" ]
    fi
    # 5. a session idle for 35 s outlives the host's 30 s idle limit (the front end feeds empty records of type 250)
    printf 'SELECT 304;\n\\! sleep 35\nSELECT 305;\n' > "$TEST_DIR/tls3_idle.sql"
    PGPASSWORD='Tls3-Root-9' "$PG_BIN/psql" "$(t3_conn 18381 "")" -At -f "$TEST_DIR/tls3_idle.sql" > "$TEST_DIR/tls3_idle.out" 2>&1 || true
    [ "$(tr '\n' ' ' < "$TEST_DIR/tls3_idle.out")" = "304 305 " ]
    # 6. a client that sends a record of the front end's private type (251) is cut off
    python3 - 18381 <<'PY' > "$TEST_DIR/tls3_251.out"
import socket, struct, sys
port = int(sys.argv[1])
s = socket.create_connection(("127.0.0.1", port), timeout=30)
s.sendall(struct.pack("!II", 8, 80877103))
print(s.recv(1).decode())
s.sendall(b"\xfb\x03\x03\x00\x09" + b"r" + struct.pack("!I", 8) + b"\0\0\0\0")
print("closed" if s.recv(100) == b"" else "open")
PY
    [ "$(tr '\n' ' ' < "$TEST_DIR/tls3_251.out")" = "S closed " ]
    [ "$(t3_q 18381 "" "SELECT 306;")" = "306" ]
    t3_down
    # 7. v0.9.10: name constraints are evaluated (v0.9.9 refused the CA as an unknown critical extension): a
    #    permitted dNSName subtree does not restrict a client certificate that has no dNSName
    t3_up 18382 18383 --tls-client-ca "$T3_C/root.pem"
    T3_OUT=$(t3_q 18383 "sslcert=$T3_C/ncclient.chain.pem sslkey=$T3_C/ncclient.key" "SELECT 307;")
    [ "$T3_OUT" = "307" ]
    [ "$(t3_q 18383 "sslcert=$T3_C/client.pem sslkey=$T3_C/client.key" "SELECT 308;")" = "308" ]
    t3_down
    [ -z "$(ls -a "$T3_D" | grep '^\.tls' || true)" ]
    echo "✓ Test 50 (tls3): TLS passed through to server processes that take turns (kosha-serve --engine-tls --sessions: channel binding, client certificates, rows seen across sessions, a reader waiting for a transaction, pgbench in three modes, a 35 s idle session, private record type refused) & a name-constrained CA applied (v0.9.10) verified!"
else
    echo "✓ Test 50 (tls3): TLS passed through with --sessions skipped (needs psql and openssl)"
fi
