# Test group: TLS 1.3 inside the pgwire server (src/tls13.t1 wired into src/pgwire.t1). Ports 15860-15869 and 16580-16599.
if [ -n "$PG_BIN" ] && command -v openssl >/dev/null 2>&1; then
    TL_DIR="$TEST_DIR/tls_live"
    TL_C="$TEST_DIR/tls_certs"
    mkdir -p "$TL_DIR" "$TL_C/other"
    sh tools/tls/mkcert.sh "$TL_C" localhost >/dev/null
    sh tools/tls/mkcert.sh "$TL_C/other" localhost >/dev/null
    YANTRA_STEPS=20000000 YANTRA_FILES="$TL_DIR" sassembly-run build/kosha_t1.elf >/dev/null 2>&1
    head -c 64 /dev/urandom > "$TL_DIR/.entropy"
    # key and certificate reach the server through its input window, as the launcher does it:
    # "KOSHAIN1", then for each part a tag octet, a two-octet length and the value (2 = key, 3 = certificate)
    tl_part() { local n; n=$(wc -c < "$2" | tr -d ' '); printf "\\$(printf '%03o' "$1")\\$(printf '%03o' $((n / 256)))\\$(printf '%03o' $((n % 256)))"; cat "$2"; }
    { printf 'KOSHAIN1'; tl_part 2 "$TL_C/tls_seed"; tl_part 3 "$TL_C/tls_cert"; } > "$TEST_DIR/tl_input"
    { printf 'KOSHAIN1'; tl_part 3 "$TL_C/tls_cert"; } > "$TEST_DIR/tl_input_nokey"
    TL_INPUT="$TEST_DIR/tl_input"
    tl_serve() {  # port
        env ${TL_INPUT:+YANTRA_INPUT="$TL_INPUT" YANTRA_INPUT_NAME=tls} YANTRA_STEPS=4000000000 yantra-run --files "$TL_DIR" --record-events "$TEST_DIR/tl$1.log" --listen "127.0.0.1:$1" build/kosha_pg.elf > /dev/null 2> "$TEST_DIR/tl$1.err" &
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
    echo "$TL_OUT" | grep -qx "901|5"
    # the statement text never crossed the socket in clear: the recorded socket octets do not contain it
    if grep -a -q "SUM(val1)" "$TEST_DIR/tl15860.log"; then false; fi
    if strings -a "$TEST_DIR/tl15860.log" | grep -q "75500"; then false; fi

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
        -c "SELECT COUNT(*), SUM(val1) FROM t WHERE id = 901;" 2>&1 || true)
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

    # 6. no key handed over: the server answers 'N'; sslmode=require is refused by the client
    TL_INPUT="$TEST_DIR/tl_input_nokey"
    tl_serve 15868
    TL_REQ=$("$PG_BIN/psql" "$(tl_conn 15868) sslmode=require" -At -c "SELECT 1;" 2>&1 || true)
    kill "$TL_PID" 2>/dev/null || true; wait "$TL_PID" 2>/dev/null || true
    echo "$TL_REQ" | grep -q "server does not support SSL"
    # key and certificate lying in the data directory (where v0.9.6 read them) are not used: still 'N'
    cp "$TL_C/tls_cert" "$TL_DIR/.tls_cert"
    cp "$TL_C/tls_seed" "$TL_DIR/.tls_key"
    TL_INPUT=""
    tl_serve 15868
    TL_REQ=$("$PG_BIN/psql" "$(tl_conn 15868) sslmode=require" -At -c "SELECT 1;" 2>&1 || true)
    kill "$TL_PID" 2>/dev/null || true; wait "$TL_PID" 2>/dev/null || true
    echo "$TL_REQ" | grep -q "server does not support SSL"
    rm -f "$TL_DIR/.tls_key" "$TL_DIR/.tls_cert"
    # without the install secret there is nothing to derive session randomness from: TLS is not offered either
    TL_INPUT="$TEST_DIR/tl_input"
    mv "$TL_DIR/.entropy" "$TEST_DIR/tl_entropy_aside"
    tl_serve 15868
    TL_REQ=$("$PG_BIN/psql" "$(tl_conn 15868) sslmode=require" -At -c "SELECT 1;" 2>&1 || true)
    kill "$TL_PID" 2>/dev/null || true; wait "$TL_PID" 2>/dev/null || true
    echo "$TL_REQ" | grep -q "server does not support SSL"
    mv "$TEST_DIR/tl_entropy_aside" "$TL_DIR/.entropy"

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
    echo "$TL_LOUT" | grep -qx "951|77"
    # the launcher took the key and certificate out of the data directory again
    [ ! -e "$TL_ED/.tls_key" ]
    [ ! -e "$TL_ED/.tls_cert" ]
    head -c 8 "$TL_ED/कोषसूची" | grep -q "KOSHATDE"
    # an RSA key is refused by the launcher (Ed25519 and ECDSA P-256 are the two the server can sign with)
    openssl req -x509 -newkey rsa:2048 -nodes -days 2 -subj "/CN=localhost" -keyout "$TL_C/rsa.key" -out "$TL_C/rsa.pem" 2>/dev/null
    TL_RSA=$(scripts/kosha-serve --data "$TL_ED" --port 15869 --key-file "$TL_KD/kosha_master.pem" --tls-cert "$TL_C/rsa.pem" --tls-key "$TL_C/rsa.key" 2>&1 || true)
    echo "$TL_RSA" | grep -q "takes an Ed25519 or ECDSA P-256 key and certificate"
    [ ! -e "$TL_ED/.tls_key" ]
    [ ! -e "$TL_ED/.tls_key.der" ]
    echo "✓ Test 35: TLS 1.3 inside the server (psql verify-full, wrong CA refused, 16K+ results, extended protocol, SCRAM inside TLS, openssl s_client, 'N' without key or secret, key files in the data directory ignored, launcher --tls-cert with encrypted data files) verified!"
else
    echo "✓ Test 35: TLS 1.3 inside the server skipped (needs psql and openssl)"
fi

# Test 35b (v0.9.7): ECDSA P-256 certificate, SCRAM-SHA-256-PLUS, HelloRetryRequest, client certificates, key
# material through the input window, TLS passed through the front end. Ports 16580-16599.
if [ -n "$PG_BIN" ] && command -v openssl >/dev/null 2>&1; then
    TB_D="$TEST_DIR/tlsb_data"
    TB_C="$TEST_DIR/tlsb_certs"
    mkdir -p "$TB_D" "$TB_C"
    # --make-cert makes the two key types the server's own TLS takes (and still RSA for the front end)
    scripts/kosha-front --make-cert "$TB_C/ec" --cert-type ecdsa >/dev/null
    scripts/kosha-front --make-cert "$TB_C/ed" --cert-type ed25519 >/dev/null
    scripts/kosha-front --make-cert "$TB_C/ec2" --cert-type ecdsa >/dev/null
    openssl x509 -in "$TB_C/ec/kosha-front.crt" -noout -text | grep -q "ecdsa-with-SHA256"
    openssl x509 -in "$TB_C/ed/kosha-front.crt" -noout -text | grep -q "Public Key Algorithm: ED25519"
    TB_EC=(--tls-cert "$TB_C/ec/kosha-front.crt" --tls-key "$TB_C/ec/kosha-front.key")
    TB_ED=(--tls-cert "$TB_C/ed/kosha-front.crt" --tls-key "$TB_C/ed/kosha-front.key")
    # client CA (Ed25519) and client certificates for two roles; a certificate from a foreign CA
    openssl req -x509 -newkey ed25519 -nodes -days 30 -subj "/CN=kosha client CA" -keyout "$TB_C/ca.key" -out "$TB_C/ca.pem" 2>/dev/null
    openssl req -x509 -newkey ed25519 -nodes -days 30 -subj "/CN=another CA" -keyout "$TB_C/ca2.key" -out "$TB_C/ca2.pem" 2>/dev/null
    tb_client() {  # name ca-prefix file-prefix
        openssl req -new -newkey ed25519 -nodes -subj "/CN=$1" -keyout "$TB_C/$3.key" -out "$TB_C/$3.csr" 2>/dev/null
        openssl x509 -req -in "$TB_C/$3.csr" -CA "$TB_C/$2.pem" -CAkey "$TB_C/$2.key" -CAcreateserial -days 30 -out "$TB_C/$3.pem" 2>/dev/null
        chmod 600 "$TB_C/$3.key"
    }
    tb_client tlsroot ca tlsroot
    tb_client other ca other
    tb_client tlsroot ca2 forged
    tb_cli() { YANTRA_STEPS=1000000000 YANTRA_FILES="$TB_D" sassembly-run build/kosha_t1.elf "$@" 2>/dev/null; }
    YANTRA_STEPS=20000000 YANTRA_FILES="$TB_D" sassembly-run build/kosha_t1.elf >/dev/null 2>&1
    head -c 64 /dev/urandom > "$TB_D/.entropy"
    tb_cli auth-init tlsroot 'Tls-Root-9' 64 >/dev/null
    tb_cli auth-proxy-init "$(head -c 32 /dev/urandom | xxd -p -c 64)" >/dev/null
    tb_up() {  # port [kosha-serve args]; leaves TB_PID
        local port="$1"; shift
        : > "$TEST_DIR/tlsb.err"
        scripts/kosha-serve --data "$TB_D" --port "$port" "$@" > "$TEST_DIR/tlsb.out" 2> "$TEST_DIR/tlsb.err" &
        TB_PID=$!
        for _ in $(seq 1 600); do grep -q "socket: listening" "$TEST_DIR/tlsb.err" 2>/dev/null && break; sleep 0.05; done
    }
    tb_down() { kill "$TB_PID" 2>/dev/null || true; wait "$TB_PID" 2>/dev/null || true; }
    tb_q() {  # port extra-conninfo sql [password]
        PGPASSWORD="${4:-Tls-Root-9}" PGCONNECT_TIMEOUT=60 "$PG_BIN/psql" "host=localhost hostaddr=127.0.0.1 port=$1 user=tlsroot dbname=kosha $2" -Atc "$3" 2>&1 || true
    }
    TB_VF="sslmode=verify-full sslrootcert=$TB_C/ec/kosha-front.crt"

    # 1. ECDSA P-256 certificate: verify-full, and the password login is bound to this TLS session
    #    (libpq completes channel_binding=require only after a SCRAM-SHA-256-PLUS exchange)
    tb_up 16580 "${TB_EC[@]}"
    grep -q "ECDSA P-256 certificate" "$TEST_DIR/tlsb.out"
    [ "$(tb_q 16580 "$TB_VF channel_binding=require" "SELECT 61;")" = "61" ]
    wait "$TB_PID" || true
    # the private key was handed over through the input window: nothing of it in the data directory, before or after
    [ ! -e "$TB_D/.tls_key" ]
    [ ! -e "$TB_D/.tls_cert" ]
    tb_up 16580 "${TB_EC[@]}"
    [ ! -e "$TB_D/.tls_key" ]
    [ ! -e "$TB_D/.tls_cert" ]
    tb_q 16580 "$TB_VF channel_binding=require" "SELECT 62;" wrong-password | grep -q "FATAL"
    tb_down
    # a client that does not bind (channel_binding=disable sends the plain mechanism) still logs in
    tb_up 16580 "${TB_EC[@]}"
    [ "$(tb_q 16580 "$TB_VF channel_binding=disable" "SELECT 63;")" = "63" ]
    wait "$TB_PID" || true
    # openssl: the ECDSA certificate verifies; a client that sends no x25519 share is answered with a
    # HelloRetryRequest (two ServerHello messages in the trace) and the handshake completes
    tb_up 16581 "${TB_EC[@]}"
    TB_SC=$( (sleep 2) | openssl s_client -connect 127.0.0.1:16581 -starttls postgres -CAfile "$TB_C/ec/kosha-front.crt" -servername localhost -groups P-256:X25519 -msg 2>&1 || true)
    tb_down
    grep -q "Verify return code: 0 (ok)" <<< "$TB_SC"
    grep -q "TLS_CHACHA20_POLY1305_SHA256" <<< "$TB_SC"
    [ "$(grep -c "ServerHello" <<< "$TB_SC")" -eq 2 ]
    grep -qi "Peer signature type: ecdsa" <<< "$TB_SC"

    # 2. Ed25519 certificate: SCRAM-SHA-256-PLUS is not offered (no client could complete it), so a client
    #    that insists on channel binding stops by itself, and an ordinary login works
    tb_up 16582 "${TB_ED[@]}"
    grep -q "Ed25519 certificate" "$TEST_DIR/tlsb.out"
    grep -q "SCRAM-SHA-256-PLUS is not offered" "$TEST_DIR/tlsb.out"
    [ "$(tb_q 16582 "sslmode=verify-full sslrootcert=$TB_C/ed/kosha-front.crt" "SELECT 64;")" = "64" ]
    wait "$TB_PID" || true
    tb_up 16582 "${TB_ED[@]}"
    tb_q 16582 "sslmode=verify-full sslrootcert=$TB_C/ed/kosha-front.crt channel_binding=require" "SELECT 65;" | grep -q "did not offer an authentication method that supports channel binding"
    tb_down

    # 3. client certificates, asked for but optional: a certificate signed by the CA logs in as its common name
    #    only; a certificate from another CA fails the handshake; no certificate is still allowed
    TB_CA=("${TB_EC[@]}" --tls-client-ca "$TB_C/ca.pem")
    tb_up 16583 "${TB_CA[@]}"
    grep -q "client certificates are asked for" "$TEST_DIR/tlsb.out"
    [ "$(tb_q 16583 "$TB_VF sslcert=$TB_C/tlsroot.pem sslkey=$TB_C/tlsroot.key channel_binding=require" "SELECT 66;")" = "66" ]
    wait "$TB_PID" || true
    tb_up 16583 "${TB_CA[@]}"
    tb_q 16583 "$TB_VF sslcert=$TB_C/other.pem sslkey=$TB_C/other.key" "SELECT 67;" | grep -q "FATAL:  access denied"
    tb_down
    tb_up 16583 "${TB_CA[@]}"
    TB_FORGED=$(tb_q 16583 "$TB_VF sslcert=$TB_C/forged.pem sslkey=$TB_C/forged.key" "SELECT 68;")
    tb_down
    [ "$TB_FORGED" != "68" ]
    grep -qi "alert\|SSL error\|closed" <<< "$TB_FORGED"
    tb_up 16583 "${TB_CA[@]}"
    [ "$(tb_q 16583 "$TB_VF sslcert=$TB_C/absent.pem sslkey=$TB_C/absent.key" "SELECT 69;")" = "69" ]
    wait "$TB_PID" || true
    # openssl s_client presents the certificate too (the server asks for Ed25519 signatures)
    tb_up 16584 "${TB_CA[@]}"
    TB_SC=$( (sleep 2) | openssl s_client -connect 127.0.0.1:16584 -starttls postgres -CAfile "$TB_C/ec/kosha-front.crt" -servername localhost -cert "$TB_C/tlsroot.pem" -key "$TB_C/tlsroot.key" 2>&1 || true)
    tb_down
    grep -q "Verify return code: 0 (ok)" <<< "$TB_SC"
    grep -qi "Requested Signature Algorithms: ed25519" <<< "$TB_SC"
    if grep -qi "alert" <<< "$TB_SC"; then false; fi

    # 4. client certificates required: no certificate, or no TLS at all, is refused before any password is asked
    TB_RQ=("${TB_CA[@]}" --tls-require-client-cert)
    tb_up 16585 "${TB_RQ[@]}"
    grep -q "client certificates are REQUIRED" "$TEST_DIR/tlsb.out"
    tb_q 16585 "$TB_VF sslcert=$TB_C/absent.pem sslkey=$TB_C/absent.key" "SELECT 70;" | grep -q "FATAL:  access denied"
    tb_down
    tb_up 16585 "${TB_RQ[@]}"
    tb_q 16585 "sslmode=disable" "SELECT 71;" | grep -q "FATAL:  access denied"
    tb_down
    tb_up 16585 "${TB_RQ[@]}"
    [ "$(tb_q 16585 "$TB_VF sslcert=$TB_C/tlsroot.pem sslkey=$TB_C/tlsroot.key" "SELECT 72;")" = "72" ]
    wait "$TB_PID" || true
    # the certificate is a second factor, not a replacement: the wrong password still fails
    tb_up 16585 "${TB_RQ[@]}"
    tb_q 16585 "$TB_VF sslcert=$TB_C/tlsroot.pem sslkey=$TB_C/tlsroot.key" "SELECT 73;" wrong-password | grep -q "FATAL"
    tb_down

    # 5. launcher refusals
    TB_OUT=$(scripts/kosha-serve --data "$TB_D" --port 16586 --tls-cert "$TB_C/ec/kosha-front.crt" --tls-key "$TB_C/ed/kosha-front.key" 2>&1 || true)
    grep -q "the certificate has an ECDSA P-256 key" <<< "$TB_OUT"
    TB_OUT=$(scripts/kosha-serve --data "$TB_D" --port 16586 --tls-cert "$TB_C/ec/kosha-front.crt" --tls-key "$TB_C/ec2/kosha-front.key" 2>&1 || true)
    grep -q "is not the private key of --tls-cert" <<< "$TB_OUT"
    TB_OUT=$(scripts/kosha-serve --data "$TB_D" --port 16586 "${TB_EC[@]}" --front 127.0.0.1:16587 --engine-tls --sessions 2 2>&1 || true)
    grep -q "cannot be combined with --sessions" <<< "$TB_OUT"
    # (v0.9.8: P-256 and RSA-2048 anchors are accepted now; a P-384 one is not)
    openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:secp384r1 -nodes -days 30 -subj "/CN=p384 CA" -keyout "$TB_C/p384ca.key" -out "$TB_C/p384ca.pem" 2>/dev/null
    TB_OUT=$(scripts/kosha-serve --data "$TB_D" --port 16586 "${TB_EC[@]}" --tls-client-ca "$TB_C/p384ca.pem" 2>&1 || true)
    grep -q "must be a certificate with an Ed25519, ECDSA P-256 or RSA-2048 key" <<< "$TB_OUT"
    [ -z "$(ls -a "$TB_D" | grep '^\.tls' || true)" ]

    # 6. TLS passed through the front end: the server ends TLS (channel binding still works end to end) and
    #    learns the client address from a signed message the front end sends ahead of the handshake
    tb_up 16588 "${TB_EC[@]}"
    PGPASSWORD='Tls-Root-9' "$PG_BIN/psql" "host=localhost hostaddr=127.0.0.1 port=16588 user=tlsroot dbname=kosha $TB_VF" \
        -c "CREATE RINGFENCE RULE 10 tlsroot 127.0.0.1/32 SCRAM;" -c "CREATE RINGFENCE RULE 99 all 0.0.0.0/0 DENY;" >/dev/null 2>&1 || true
    wait "$TB_PID" || true
    tb_front() {  # server-port front-port [args]
        local sport="$1" fport="$2"; shift 2
        : > "$TEST_DIR/tlsb.err"
        scripts/kosha-serve --data "$TB_D" --port "$sport" --front "127.0.0.1:$fport" --engine-tls "${TB_EC[@]}" "$@" > "$TEST_DIR/tlsb.out" 2> "$TEST_DIR/tlsb.err" &
        TB_PID=$!
        for _ in $(seq 1 600); do grep -q "kosha-front: listening" "$TEST_DIR/tlsb.err" 2>/dev/null && grep -q "socket: listening" "$TEST_DIR/tlsb.err" 2>/dev/null && break; sleep 0.05; done
        sleep 0.15
    }
    tb_front 16589 16590 --sign-address --require-tls
    grep -q "TLS passed through to the server" "$TEST_DIR/tlsb.err"
    [ "$(tb_q 16590 "$TB_VF channel_binding=require" "SELECT 74;")" = "74" ]
    [ "$(tb_q 16590 "$TB_VF" "SELECT 75;")" = "75" ]
    # an address claimed by the client inside the TLS session is not signed: refused
    tb_q 16590 "$TB_VF options='-c client_ip=10.9.9.9'" "SELECT 76;" | grep -q "FATAL:  access denied"
    tb_q 16590 "sslmode=disable" "SELECT 77;" | grep -q "accepts TLS connections only"
    tb_down; sleep 0.2
    # the signed message itself, sent by hand: the address in it is the one the ringfence rules judge
    tb_probe() {  # port address signer [signature]
        local seq sig
        seq=$(python3 -c 'import time; print(int(time.time() * 1000000))')
        sig=$(tb_cli auth-proxy-sign "$3" "$2" "$seq" | grep -E '^[A-Za-z0-9+/]{43}=$' | tail -1)
        tb_up "$1" "${TB_EC[@]}"
        python3 tools/tls/pre_probe.py "$1" tlsroot "$2" "$seq" "${4:-$sig}"
        tb_down
    }
    [ "$(tb_probe 16591 127.0.0.1 @tls)" = "R" ]
    [ "$(tb_probe 16592 10.7.7.7 @tls)" = "E" ]
    [ "$(tb_probe 16593 127.0.0.1 tlsroot)" = "E" ]
    [ "$(tb_probe 16594 127.0.0.1 @tls AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=)" = "E" ]
    tb_cli audit-verify | grep -q "लेखपरीक्षा | 1 "
    echo "✓ Test 35b: TLS inside the server, v0.9.7 (ECDSA P-256 certificate, SCRAM-SHA-256-PLUS with channel_binding=require, HelloRetryRequest, Ed25519 client certificates optional & required, key through the input window, TLS passed through the front end with a signed client address) verified!"
else
    echo "✓ Test 35b: TLS inside the server, v0.9.7 skipped (needs psql and openssl)"
fi
