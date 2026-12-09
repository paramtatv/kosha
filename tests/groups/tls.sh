# Test group: TLS 1.3 inside the pgwire server (src/tls13.t1 wired into src/pgwire.t1). Ports 15860-15869.
if [ -n "$PG_BIN" ] && command -v openssl >/dev/null 2>&1; then
    TL_DIR="$TEST_DIR/tls_live"
    TL_C="$TEST_DIR/tls_certs"
    mkdir -p "$TL_DIR" "$TL_C/other"
    sh tools/tls/mkcert.sh "$TL_C" localhost >/dev/null
    sh tools/tls/mkcert.sh "$TL_C/other" localhost >/dev/null
    YANTRA_STEPS=20000000 YANTRA_FILES="$TL_DIR" sassembly-run build/kosha_t1.elf >/dev/null 2>&1
    head -c 64 /dev/urandom > "$TL_DIR/.entropy"
    cp "$TL_C/tls_cert" "$TL_DIR/.tls_cert"
    cp "$TL_C/tls_seed" "$TL_DIR/.tls_key"
    tl_serve() {  # port
        YANTRA_STEPS=4000000000 yantra-run --files "$TL_DIR" --record-events "$TEST_DIR/tl$1.log" --listen "127.0.0.1:$1" build/kosha_pg.elf > /dev/null 2> "$TEST_DIR/tl$1.err" &
        TL_PID=$!
        for _ in $(seq 1 100); do grep -q "socket: listening" "$TEST_DIR/tl$1.err" 2>/dev/null && break; sleep 0.05; done
    }
    tl_conn() { echo "host=localhost hostaddr=127.0.0.1 port=$1 user=x dbname=kosha"; }

    # 1. psql checks the certificate chain and host name (verify-full), then runs statements over TLS
    tl_serve 15860
    TL_OUT=$("$PG_BIN/psql" "$(tl_conn 15860) sslmode=verify-full sslrootcert=$TL_C/cert.pem" -At \
        -c "SELECT COUNT(*), SUM(val1) FROM t;" -c "INSERT INTO t VALUES (901, 5, 1); SELECT 7;" \
        -c "SELECT id, val1 FROM t WHERE id = 901;" 2>&1 || true)
    wait "$TL_PID" || true
    echo "$TL_OUT" | grep -qx "3|75500"
    echo "$TL_OUT" | grep -qx "INSERT 0 1"
    echo "$TL_OUT" | grep -qx "901|5|1"
    # the statement text never crossed the socket in clear: the recorded socket octets do not contain it
    ! grep -a -q "SUM(val1)" "$TEST_DIR/tl15860.log"
    ! strings -a "$TEST_DIR/tl15860.log" | grep -q "75500"

    # 2. a client that trusts another certificate refuses the server, and nothing is written
    tl_serve 15861
    TL_BAD=$("$PG_BIN/psql" "$(tl_conn 15861) sslmode=verify-full sslrootcert=$TL_C/other/cert.pem" -At \
        -c "INSERT INTO t VALUES (902, 5, 1);" 2>&1 || true)
    kill "$TL_PID" 2>/dev/null || true; wait "$TL_PID" 2>/dev/null || true
    echo "$TL_BAD" | grep -qi "certificate verify failed"
    YANTRA_STEPS=200000000 YANTRA_FILES="$TL_DIR" sassembly-run build/kosha_t1.elf find 902 2>&1 | grep -q "वृक्षअप्राप्तम्"

    # 3. results larger than one TLS record (16,384 octets), and the extended protocol through pgbench
    tl_serve 15862
    {
        echo "BEGIN;"
        for i in $(seq 1 1500); do echo "INSERT INTO t VALUES ($((20000 + i)), $((i * 7)), 1);"; done
        echo "COMMIT;"
    } > "$TEST_DIR/tl_load.sql"
    PGSSLMODE=verify-full PGSSLROOTCERT="$TL_C/cert.pem" "$PG_BIN/psql" "$(tl_conn 15862)" -q -f "$TEST_DIR/tl_load.sql" >/dev/null 2>&1 || true
    wait "$TL_PID" || true
    tl_serve 15863
    TL_BIG=$(PGSSLMODE=verify-full PGSSLROOTCERT="$TL_C/cert.pem" "$PG_BIN/psql" "$(tl_conn 15863)" -At -c "SELECT * FROM t WHERE id BETWEEN 20001 AND 21500;" 2>&1 || true)
    wait "$TL_PID" || true
    [ "$(echo "$TL_BIG" | wc -l | tr -d ' ')" -eq 1500 ]
    [ "$(echo "$TL_BIG" | wc -c | tr -d ' ')" -gt 16384 ]
    [ "$(echo "$TL_BIG" | awk -F'|' '{s += $2} END {print s}')" -eq $((7 * 1500 * 1501 / 2)) ]
    grep -qx "21500|10500|1" <<< "$TL_BIG"
    # extended protocol (Parse/Bind/Execute) inside the TLS session
    printf '%s\n' 'INSERT INTO t VALUES ($1, $2, 1) \bind 30001 11 \g' 'SELECT * FROM t WHERE id = $1 \bind 30001 \g' \
        'SELECT * FROM t WHERE id = $1 \bind 901 \g' 'SELECT * FROM t WHERE id = $1 \bind 30001 \g' > "$TEST_DIR/tl_ext.sql"
    tl_serve 15864
    TL_EXT=$(PGSSLMODE=verify-full PGSSLROOTCERT="$TL_C/cert.pem" "$PG_BIN/psql" "$(tl_conn 15864)" -At -f "$TEST_DIR/tl_ext.sql" 2>&1 || true)
    wait "$TL_PID" || true
    echo "$TL_EXT" | grep -qx "INSERT 0 1"
    [ "$(echo "$TL_EXT" | grep -cx "30001|11|1")" -eq 2 ]
    echo "$TL_EXT" | grep -qx "901|5|1"

    # 4. password login (SCRAM-SHA-256) inside the TLS session
    tl_serve 15865
    "$PG_BIN/psql" "$(tl_conn 15865) sslmode=verify-full sslrootcert=$TL_C/cert.pem" -At \
        -c "CREATE ROLE tlsrole WITH PASSWORD 'Tls-Secret-9' ADMIN;" >/dev/null 2>&1 || true
    wait "$TL_PID" || true
    tl_serve 15866
    TL_SCRAM=$(PGPASSWORD='Tls-Secret-9' "$PG_BIN/psql" "host=localhost hostaddr=127.0.0.1 port=15866 user=tlsrole dbname=kosha sslmode=verify-full sslrootcert=$TL_C/cert.pem" -At \
        -c "SELECT COUNT(*) FROM t WHERE id = 901;" 2>&1 || true)
    wait "$TL_PID" || true
    echo "$TL_SCRAM" | grep -q "^1|"
    tl_serve 15866
    TL_SCRAM_BAD=$(PGPASSWORD='wrong' "$PG_BIN/psql" "host=localhost hostaddr=127.0.0.1 port=15866 user=tlsrole dbname=kosha sslmode=verify-full sslrootcert=$TL_C/cert.pem" -At \
        -c "SELECT 1;" 2>&1 || true)
    kill "$TL_PID" 2>/dev/null || true; wait "$TL_PID" 2>/dev/null || true
    echo "$TL_SCRAM_BAD" | grep -q "FATAL"

    # 5. openssl s_client with the PostgreSQL STARTTLS: TLS 1.3, the one cipher suite, the certificate verifies
    tl_serve 15867
    TL_SC=$( (sleep 2) | openssl s_client -connect 127.0.0.1:15867 -starttls postgres -CAfile "$TL_C/cert.pem" -servername localhost 2>&1 || true)
    kill "$TL_PID" 2>/dev/null || true; wait "$TL_PID" 2>/dev/null || true
    echo "$TL_SC" | grep -q "TLSv1.3"
    echo "$TL_SC" | grep -q "TLS_CHACHA20_POLY1305_SHA256"
    echo "$TL_SC" | grep -q "Verify return code: 0 (ok)"

    # 6. no key file: the server answers 'N'; sslmode=require is refused by the client, a plain session still works
    mv "$TL_DIR/.tls_key" "$TEST_DIR/tl_key_aside"
    tl_serve 15868
    TL_REQ=$("$PG_BIN/psql" "$(tl_conn 15868) sslmode=require" -At -c "SELECT 1;" 2>&1 || true)
    kill "$TL_PID" 2>/dev/null || true; wait "$TL_PID" 2>/dev/null || true
    echo "$TL_REQ" | grep -q "server does not support SSL"
    # without the install secret there is nothing to derive session randomness from: TLS is not offered either
    mv "$TEST_DIR/tl_key_aside" "$TL_DIR/.tls_key"
    mv "$TL_DIR/.entropy" "$TEST_DIR/tl_entropy_aside"
    tl_serve 15868
    TL_REQ=$("$PG_BIN/psql" "$(tl_conn 15868) sslmode=require" -At -c "SELECT 1;" 2>&1 || true)
    kill "$TL_PID" 2>/dev/null || true; wait "$TL_PID" 2>/dev/null || true
    echo "$TL_REQ" | grep -q "server does not support SSL"
    mv "$TEST_DIR/tl_entropy_aside" "$TL_DIR/.entropy"
    rm -f "$TL_DIR/.tls_key" "$TL_DIR/.tls_cert"

    # 7. the launcher provisions TLS from PEM files, together with a master key kept outside (encrypted data files)
    TL_KD="$TEST_DIR/tls_kdir"
    TL_ED="$TEST_DIR/tls_enc"
    mkdir -p "$TL_KD" "$TL_ED"
    YANTRA_STEPS=200000000 YANTRA_FILES="$TL_KD" sassembly-run build/kosha_t1.elf tde-init "$(head -c 32 /dev/urandom | xxd -p -c 64)" >/dev/null 2>&1
    [ -s "$TL_KD/kosha_master.pem" ]
    scripts/kosha-serve --data "$TL_ED" --port 15869 --key-file "$TL_KD/kosha_master.pem" --tls-cert "$TL_C/cert.pem" --tls-key "$TL_C/key.pem" > "$TEST_DIR/tl_serve.out" 2> "$TEST_DIR/tl_serve.err" &
    TL_SPID=$!
    for _ in $(seq 1 600); do grep -q "socket: listening" "$TEST_DIR/tl_serve.err" 2>/dev/null && break; sleep 0.05; done
    grep -q "TLS 1.3 inside the server" "$TEST_DIR/tl_serve.out"
    TL_LOUT=$("$PG_BIN/psql" "$(tl_conn 15869) sslmode=verify-full sslrootcert=$TL_C/cert.pem" -At \
        -c "INSERT INTO t VALUES (951, 77, 1);" -c "SELECT id, val1 FROM t WHERE id = 951;" 2>&1 || true)
    wait "$TL_SPID" || true
    echo "$TL_LOUT" | grep -qx "951|77|1"
    # the launcher took the key and certificate out of the data directory again
    [ ! -e "$TL_ED/.tls_key" ] && [ ! -e "$TL_ED/.tls_cert" ]
    head -c 8 "$TL_ED/कोषसूची" | grep -q "KOSHATDE"
    # a key that is not Ed25519 is refused by the launcher
    openssl req -x509 -newkey rsa:2048 -nodes -days 2 -subj "/CN=localhost" -keyout "$TL_C/rsa.key" -out "$TL_C/rsa.pem" 2>/dev/null
    TL_RSA=$(scripts/kosha-serve --data "$TL_ED" --port 15869 --key-file "$TL_KD/kosha_master.pem" --tls-cert "$TL_C/rsa.pem" --tls-key "$TL_C/rsa.key" 2>&1 || true)
    echo "$TL_RSA" | grep -q "Ed25519 key and certificate only"
    [ ! -e "$TL_ED/.tls_key" ] && [ ! -e "$TL_ED/.tls_key.der" ]
    echo "✓ Test 35: TLS 1.3 inside the server (psql verify-full, wrong CA refused, 16K+ results, extended protocol, SCRAM inside TLS, openssl s_client, 'N' without key or secret, launcher --tls-cert with encrypted data files) verified!"
else
    echo "✓ Test 35: TLS 1.3 inside the server skipped (needs psql and openssl)"
fi
