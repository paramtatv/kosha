# Test group: TLS inside the pgwire server, v0.9.8 additions. Ports 16400-16449.
# Test 43: P-256 client certificates, certificate chains, RSA-2048 CAs, extensions, a revocation list, TLS_AES_128_GCM_SHA256,
# and SCRAM-SHA-256-PLUS with an Ed25519 server key in a certificate issued by an ECDSA CA.
if [ -n "$PG_BIN" ] && command -v openssl >/dev/null 2>&1; then
    T2_D="$TEST_DIR/tls2_data"
    T2_C="$TEST_DIR/tls2_certs"
    mkdir -p "$T2_D" "$T2_C"
    t2_cert() {  # name cn kind(ed25519|ecdsa) issuer-name|- [extension line ...]
        local name="$1" cn="$2" kind="$3" issuer="$4"; shift 4
        local keyargs=(-newkey ed25519)
        if [ "$kind" = ecdsa ]; then keyargs=(-newkey ec -pkeyopt ec_paramgen_curve:prime256v1); fi
        if [ "$kind" = rsa ]; then keyargs=(-newkey rsa:2048); fi
        printf '%s\n' "$@" > "$T2_C/$name.ext"
        openssl req -new "${keyargs[@]}" -nodes -subj "/CN=$cn" -keyout "$T2_C/$name.key" -out "$T2_C/$name.csr" 2>/dev/null
        if [ "$issuer" = "-" ]; then
            openssl x509 -req -sha256 -in "$T2_C/$name.csr" -signkey "$T2_C/$name.key" -days 30 -extfile "$T2_C/$name.ext" -out "$T2_C/$name.pem" 2>/dev/null
        else
            openssl x509 -req -sha256 -in "$T2_C/$name.csr" -CA "$T2_C/$issuer.pem" -CAkey "$T2_C/$issuer.key" -CAcreateserial -days 30 -extfile "$T2_C/$name.ext" -out "$T2_C/$name.pem" 2>/dev/null
        fi
        chmod 600 "$T2_C/$name.key"
    }
    T2_CAX=("basicConstraints=critical,CA:TRUE" "keyUsage=critical,keyCertSign,cRLSign")
    # server certificates: an ECDSA one, and an Ed25519 KEY in a certificate ISSUED by an ECDSA CA
    t2_cert srvca "kosha server CA" ecdsa - "${T2_CAX[@]}"
    t2_cert srvec localhost ecdsa srvca "subjectAltName=DNS:localhost,IP:127.0.0.1"
    t2_cert srved localhost ed25519 srvca "subjectAltName=DNS:localhost,IP:127.0.0.1"
    openssl x509 -in "$T2_C/srved.pem" -noout -text | grep -q "Public Key Algorithm: ED25519"
    openssl x509 -in "$T2_C/srved.pem" -noout -text | grep -q "Signature Algorithm: ecdsa-with-SHA256"
    # client side: P-256 root -> Ed25519 intermediate -> P-256 intermediate -> clients
    t2_cert root "kosha client root" ecdsa - "${T2_CAX[@]}"
    t2_cert i1 "kosha intermediate 1" ed25519 root "${T2_CAX[@]}"
    t2_cert i2 "kosha intermediate 2" ecdsa i1 "${T2_CAX[@]}"
    t2_cert direct tls2root ecdsa root "keyUsage=critical,digitalSignature" "extendedKeyUsage=clientAuth"
    t2_cert deep tls2root ecdsa i2 "extendedKeyUsage=clientAuth"
    t2_cert deeped tls2root ed25519 i2
    t2_cert srvonly tls2root ecdsa root "extendedKeyUsage=serverAuth"
    t2_cert gone tls2root ecdsa root
    t2_cert rsaroot "kosha RSA root" rsa - "${T2_CAX[@]}"
    t2_cert underrsa tls2root ecdsa rsaroot "extendedKeyUsage=clientAuth"
    cat "$T2_C/deep.pem" "$T2_C/i2.pem" "$T2_C/i1.pem" > "$T2_C/deep.chain.pem"
    cat "$T2_C/deeped.pem" "$T2_C/i2.pem" "$T2_C/i1.pem" > "$T2_C/deeped.chain.pem"
    cat "$T2_C/deep.pem" "$T2_C/i2.pem" > "$T2_C/short.chain.pem"
    # revocation lists: one names a client certificate by fingerprint line, one names an intermediate as PEM
    { echo "# revoked 2026-12-09"; openssl x509 -in "$T2_C/gone.pem" -noout -fingerprint -sha256; } > "$T2_C/crl_leaf.txt"
    cp "$T2_C/i1.pem" "$T2_C/crl_inter.pem"
    t2_cli() { YANTRA_STEPS=1000000000 YANTRA_FILES="$T2_D" sassembly-run build/kosha_t1.elf "$@" 2>/dev/null; }
    YANTRA_STEPS=20000000 YANTRA_FILES="$T2_D" sassembly-run build/kosha_t1.elf >/dev/null 2>&1
    head -c 64 /dev/urandom > "$T2_D/.entropy"
    t2_cli auth-init tls2root 'Tls2-Root-9' 64 >/dev/null
    t2_up() {  # port [kosha-serve args]; leaves T2_PID
        local port="$1"; shift
        : > "$TEST_DIR/tls2.err"
        scripts/kosha-serve --data "$T2_D" --port "$port" "$@" > "$TEST_DIR/tls2.out" 2> "$TEST_DIR/tls2.err" &
        T2_PID=$!
        for _ in $(seq 1 600); do grep -q "socket: listening" "$TEST_DIR/tls2.err" 2>/dev/null && break; sleep 0.05; done
    }
    t2_down() { kill "$T2_PID" 2>/dev/null || true; wait "$T2_PID" 2>/dev/null || true; }
    t2_q() {  # port extra-conninfo sql
        PGPASSWORD='Tls2-Root-9' PGCONNECT_TIMEOUT=120 "$PG_BIN/psql" "host=localhost hostaddr=127.0.0.1 port=$1 user=tls2root dbname=kosha sslmode=verify-full sslrootcert=$T2_C/srvca.pem $2" -Atc "$3" 2>&1 || true
    }
    T2_EC=(--tls-cert "$T2_C/srvec.pem" --tls-key "$T2_C/srvec.key")
    T2_CA=("${T2_EC[@]}" --tls-client-ca "$T2_C/root.pem")

    # 1. a P-256 client certificate under the P-256 anchor; the launcher says what it accepts
    t2_up 16400 "${T2_CA[@]}"
    grep -q "chain of up to 3 to the ECDSA P-256 anchor" "$TEST_DIR/tls2.out"
    [ "$(t2_q 16400 "sslcert=$T2_C/direct.pem sslkey=$T2_C/direct.key channel_binding=require" "SELECT 81;")" = "81" ]
    wait "$T2_PID" || true
    # 2. chains: two intermediates (Ed25519 and P-256), P-256 and Ed25519 client keys
    t2_up 16401 "${T2_CA[@]}"
    [ "$(t2_q 16401 "sslcert=$T2_C/deep.chain.pem sslkey=$T2_C/deep.key" "SELECT 82;")" = "82" ]
    wait "$T2_PID" || true
    t2_up 16401 "${T2_CA[@]}"
    [ "$(t2_q 16401 "sslcert=$T2_C/deeped.chain.pem sslkey=$T2_C/deeped.key" "SELECT 83;")" = "83" ]
    wait "$T2_PID" || true
    #    a chain with a missing intermediate, and a client certificate for server use only, fail the handshake
    t2_up 16402 "${T2_CA[@]}"
    T2_OUT=$(t2_q 16402 "sslcert=$T2_C/short.chain.pem sslkey=$T2_C/deep.key" "SELECT 84;")
    t2_down
    [ "$T2_OUT" != "84" ]
    grep -qi "unknown ca\|alert\|SSL error\|closed" <<< "$T2_OUT"
    t2_up 16402 "${T2_CA[@]}"
    T2_OUT=$(t2_q 16402 "sslcert=$T2_C/srvonly.pem sslkey=$T2_C/srvonly.key" "SELECT 85;")
    t2_down
    [ "$T2_OUT" != "85" ]
    grep -qi "unsupported certificate\|alert\|SSL error\|closed" <<< "$T2_OUT"
    # 3. revocation: a client certificate named by fingerprint, then an intermediate named by its PEM
    t2_up 16403 "${T2_CA[@]}" --tls-client-crl "$T2_C/crl_leaf.txt"
    grep -q "1 revoked certificate(s) will be refused" "$TEST_DIR/tls2.out"
    T2_OUT=$(t2_q 16403 "sslcert=$T2_C/gone.pem sslkey=$T2_C/gone.key" "SELECT 86;")
    t2_down
    [ "$T2_OUT" != "86" ]
    grep -qi "revoked\|alert\|SSL error\|closed" <<< "$T2_OUT"
    t2_up 16403 "${T2_CA[@]}" --tls-client-crl "$T2_C/crl_leaf.txt"
    [ "$(t2_q 16403 "sslcert=$T2_C/direct.pem sslkey=$T2_C/direct.key" "SELECT 87;")" = "87" ]
    wait "$T2_PID" || true
    t2_up 16404 "${T2_CA[@]}" --tls-client-crl "$T2_C/crl_inter.pem"
    T2_OUT=$(t2_q 16404 "sslcert=$T2_C/deep.chain.pem sslkey=$T2_C/deep.key" "SELECT 88;")
    t2_down
    [ "$T2_OUT" != "88" ]
    t2_up 16404 "${T2_CA[@]}" --tls-client-crl "$T2_C/crl_inter.pem"
    [ "$(t2_q 16404 "sslcert=$T2_C/direct.pem sslkey=$T2_C/direct.key" "SELECT 89;")" = "89" ]
    wait "$T2_PID" || true
    #    an RSA-2048 anchor: its sha256WithRSAEncryption signature on a P-256 client certificate is verified
    t2_up 16409 "${T2_EC[@]}" --tls-client-ca "$T2_C/rsaroot.pem"
    grep -q "to the RSA-2048 anchor" "$TEST_DIR/tls2.out"
    [ "$(t2_q 16409 "sslcert=$T2_C/underrsa.pem sslkey=$T2_C/underrsa.key" "SELECT 91;")" = "91" ]
    wait "$T2_PID" || true
    t2_up 16409 "${T2_EC[@]}" --tls-client-ca "$T2_C/rsaroot.pem"
    T2_OUT=$(t2_q 16409 "sslcert=$T2_C/direct.pem sslkey=$T2_C/direct.key" "SELECT 92;")
    t2_down
    [ "$T2_OUT" != "92" ]
    #    launcher refusals
    echo "not a fingerprint" > "$T2_C/crl_bad.txt"
    T2_OUT=$(scripts/kosha-serve --data "$T2_D" --port 16405 "${T2_CA[@]}" --tls-client-crl "$T2_C/crl_bad.txt" 2>&1 || true)
    grep -q "not a PEM certificate or a SHA-256 fingerprint" <<< "$T2_OUT"
    T2_OUT=$(scripts/kosha-serve --data "$T2_D" --port 16405 "${T2_EC[@]}" --tls-client-crl "$T2_C/crl_leaf.txt" 2>&1 || true)
    grep -q "needs --tls-client-ca" <<< "$T2_OUT"
    # 4. TLS_AES_128_GCM_SHA256: a client that offers nothing else (libpq takes its suites from the OpenSSL
    #    configuration file), a 1,500-row load and a result longer than one record, and a password login bound to the session
    printf 'openssl_conf = init\n[init]\nssl_conf = ssl\n[ssl]\nsystem_default = sd\n[sd]\nCiphersuites = TLS_AES_128_GCM_SHA256\n' > "$T2_C/aes.cnf"
    t2_up 16406 "${T2_EC[@]}"
    T2_OUT=$(OPENSSL_CONF="$T2_C/aes.cnf" t2_q 16406 "channel_binding=require" "\\conninfo")
    wait "$T2_PID" || true
    grep -q "TLS_AES_128_GCM_SHA256" <<< "$T2_OUT"
    t2_up 16406 "${T2_EC[@]}"
    { echo "BEGIN;"; for i in $(seq 1 1500); do echo "INSERT INTO t VALUES ($((40000 + i)), $((i * 7)), 1);"; done; echo "COMMIT;"; } > "$TEST_DIR/tls2_load.sql"
    OPENSSL_CONF="$T2_C/aes.cnf" PGPASSWORD='Tls2-Root-9' PGCONNECT_TIMEOUT=120 "$PG_BIN/psql" "host=localhost hostaddr=127.0.0.1 port=16406 user=tls2root dbname=kosha sslmode=verify-full sslrootcert=$T2_C/srvca.pem" -q -f "$TEST_DIR/tls2_load.sql" >/dev/null 2>&1 || true
    wait "$T2_PID" || true
    t2_up 16406 "${T2_EC[@]}"
    T2_OUT=$(OPENSSL_CONF="$T2_C/aes.cnf" t2_q 16406 "" "SELECT * FROM t WHERE id BETWEEN 40001 AND 41500;")
    wait "$T2_PID" || true
    [ "$(echo "$T2_OUT" | wc -l | tr -d ' ')" -eq 1500 ]
    [ "$(echo "$T2_OUT" | wc -c | tr -d ' ')" -gt 16384 ]
    [ "$(echo "$T2_OUT" | awk -F'|' '{s += $2} END {print s}')" -eq $((7 * 1500 * 1501 / 2)) ]
    #    without that restriction the same server and client use ChaCha20-Poly1305
    t2_up 16406 "${T2_EC[@]}"
    T2_OUT=$(t2_q 16406 "" "\\conninfo")
    wait "$T2_PID" || true
    grep -q "TLS_CHACHA20_POLY1305_SHA256" <<< "$T2_OUT"
    #    openssl s_client offering only AES-128-GCM
    t2_up 16407 "${T2_EC[@]}"
    T2_OUT=$( (sleep 2) | openssl s_client -connect 127.0.0.1:16407 -starttls postgres -CAfile "$T2_C/srvca.pem" -servername localhost -ciphersuites TLS_AES_128_GCM_SHA256 2>&1 || true)
    t2_down
    grep -q "Verify return code: 0 (ok)" <<< "$T2_OUT"
    grep -q "TLS_AES_128_GCM_SHA256" <<< "$T2_OUT"
    # 5. Ed25519 server key in a certificate issued by an ECDSA CA: SCRAM-SHA-256-PLUS is offered and completes
    t2_up 16408 --tls-cert "$T2_C/srved.pem" --tls-key "$T2_C/srved.key"
    grep -q "Ed25519 certificate" "$TEST_DIR/tls2.out"
    grep -q "are offered SCRAM-SHA-256-PLUS" "$TEST_DIR/tls2.out"
    [ "$(t2_q 16408 "channel_binding=require" "SELECT 90;")" = "90" ]
    wait "$T2_PID" || true
    [ -z "$(ls -a "$T2_D" | grep '^\.tls' || true)" ]
    echo "✓ Test 43: TLS inside the server, v0.9.8 (P-256 client certificates, chains with two intermediate CAs, an RSA-2048 CA, extendedKeyUsage, revocation list by fingerprint and by PEM, TLS_AES_128_GCM_SHA256 with psql and openssl, SCRAM-SHA-256-PLUS with an Ed25519 key under an ECDSA CA) verified!"
else
    echo "✓ Test 43: TLS inside the server, v0.9.8 skipped (needs psql and openssl)"
fi
