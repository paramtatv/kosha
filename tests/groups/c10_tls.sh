# Test group "c10_tls" (v0.9.10; sourced from tests/run_tests.sh; uses TEST_DIR and PG_BIN; TCP ports 19550-19559).
# Test 62: TLS inside the server, v0.9.10: TLS_AES_256_GCM_SHA384 (SHA-384 key schedule over the SHA-512 of
# src/ed25519.t1, AES-256) and name constraints in client-certificate chains (an intermediate and the anchor).
if [ -n "$PG_BIN" ] && command -v openssl >/dev/null 2>&1; then
    python3 tools/tls/gen.py --check src/tls13.t1
    c10_d="$TEST_DIR/c10_data"
    c10_c="$TEST_DIR/c10_certs"
    mkdir -p "$c10_d" "$c10_c"
    c10_cert() {  # name subject kind(ed25519|ecdsa) issuer-name|- [extension line ...]
        local name="$1" subj="$2" kind="$3" issuer="$4"; shift 4
        local keyargs=(-newkey ed25519)
        if [ "$kind" = ecdsa ]; then keyargs=(-newkey ec -pkeyopt ec_paramgen_curve:prime256v1); fi
        printf '%s\n' "$@" > "$c10_c/$name.ext"
        openssl req -new "${keyargs[@]}" -nodes -subj "$subj" -keyout "$c10_c/$name.key" -out "$c10_c/$name.csr" 2>/dev/null
        if [ "$issuer" = "-" ]; then
            openssl x509 -req -sha256 -in "$c10_c/$name.csr" -signkey "$c10_c/$name.key" -days 30 -extfile "$c10_c/$name.ext" -out "$c10_c/$name.pem" 2>/dev/null
        else
            openssl x509 -req -sha256 -in "$c10_c/$name.csr" -CA "$c10_c/$issuer.pem" -CAkey "$c10_c/$issuer.key" -CAcreateserial -days 30 -extfile "$c10_c/$name.ext" -out "$c10_c/$name.pem" 2>/dev/null
        fi
        chmod 600 "$c10_c/$name.key"
    }
    c10_cax=("basicConstraints=critical,CA:TRUE" "keyUsage=critical,keyCertSign,cRLSign")
    c10_cert srvca "/CN=c10 server CA" ecdsa - "${c10_cax[@]}"
    c10_cert srv "/CN=localhost" ecdsa srvca "subjectAltName=DNS:localhost,IP:127.0.0.1"
    # client side: root -> intermediate constrained to O=Kosha C10 and dNSName example.org -> clients
    c10_cert root "/CN=c10 client root" ecdsa - "${c10_cax[@]}"
    c10_cert nci "/O=Kosha C10/CN=c10 constrained" ed25519 root "${c10_cax[@]}" \
        "nameConstraints=critical,permitted;dirName:c10_dir,permitted;DNS:example.org,excluded;DNS:bad.example.org" "[c10_dir]" "O=Kosha C10"
    c10_cert inside "/O=Kosha C10/CN=c10root" ecdsa nci "subjectAltName=DNS:db.example.org"
    c10_cert outside "/O=Elsewhere/CN=c10root" ecdsa nci
    c10_cert excluded "/O=Kosha C10/CN=c10root" ecdsa nci "subjectAltName=DNS:x.bad.example.org"
    cat "$c10_c/inside.pem" "$c10_c/nci.pem" > "$c10_c/inside.chain.pem"
    cat "$c10_c/outside.pem" "$c10_c/nci.pem" > "$c10_c/outside.chain.pem"
    cat "$c10_c/excluded.pem" "$c10_c/nci.pem" > "$c10_c/excluded.chain.pem"
    # an anchor that carries name constraints itself
    c10_cert ncroot "/O=Kosha Anchor/CN=c10 constrained root" ecdsa - "${c10_cax[@]}" \
        "nameConstraints=critical,permitted;dirName:c10_dir" "[c10_dir]" "O=Kosha Anchor"
    c10_cert rin "/O=Kosha Anchor/CN=c10root" ecdsa ncroot
    c10_cert rout "/O=Kosha Other/CN=c10root" ecdsa ncroot
    c10_cli() { YANTRA_STEPS=1000000000 YANTRA_FILES="$c10_d" sassembly-run build/kosha_t1.elf "$@" 2>/dev/null; }
    YANTRA_STEPS=20000000 YANTRA_FILES="$c10_d" sassembly-run build/kosha_t1.elf >/dev/null 2>&1
    head -c 64 /dev/urandom > "$c10_d/.entropy"
    c10_cli auth-init c10root 'C10-Root-9' 64 >/dev/null
    c10_up() {  # port [kosha-serve args]; leaves c10_pid
        local port="$1"; shift
        : > "$TEST_DIR/c10.err"
        scripts/kosha-serve --data "$c10_d" --port "$port" "$@" > "$TEST_DIR/c10.out" 2> "$TEST_DIR/c10.err" &
        c10_pid=$!
        for _ in $(seq 1 600); do grep -q "socket: listening" "$TEST_DIR/c10.err" 2>/dev/null && break; sleep 0.05; done
    }
    c10_down() { kill "$c10_pid" 2>/dev/null || true; wait "$c10_pid" 2>/dev/null || true; }
    c10_q() {  # port extra-conninfo sql
        PGPASSWORD='C10-Root-9' PGCONNECT_TIMEOUT=120 "$PG_BIN/psql" "host=localhost hostaddr=127.0.0.1 port=$1 user=c10root dbname=kosha sslmode=verify-full sslrootcert=$c10_c/srvca.pem $2" -Atc "$3" 2>&1 || true
    }
    c10_srv=(--tls-cert "$c10_c/srv.pem" --tls-key "$c10_c/srv.key")

    # 1. TLS_AES_256_GCM_SHA384: a client that offers nothing else (libpq takes its suites from the OpenSSL
    #    configuration file); SCRAM-SHA-256-PLUS bound to the session; a result longer than one record
    printf 'openssl_conf = init\n[init]\nssl_conf = ssl\n[ssl]\nsystem_default = sd\n[sd]\nCiphersuites = TLS_AES_256_GCM_SHA384\n' > "$c10_c/aes256.cnf"
    c10_up 19550 "${c10_srv[@]}"
    c10_out=$(OPENSSL_CONF="$c10_c/aes256.cnf" c10_q 19550 "channel_binding=require" "\\conninfo")
    wait "$c10_pid" || true
    grep -q "TLS_AES_256_GCM_SHA384" <<< "$c10_out"
    c10_up 19551 "${c10_srv[@]}"
    { echo "BEGIN;"; for i in $(seq 1 1500); do echo "INSERT INTO t VALUES ($((60000 + i)), $((i * 3)), 1);"; done; echo "COMMIT;"; } > "$TEST_DIR/c10_load.sql"
    OPENSSL_CONF="$c10_c/aes256.cnf" PGPASSWORD='C10-Root-9' PGCONNECT_TIMEOUT=120 "$PG_BIN/psql" "host=localhost hostaddr=127.0.0.1 port=19551 user=c10root dbname=kosha sslmode=verify-full sslrootcert=$c10_c/srvca.pem" -q -f "$TEST_DIR/c10_load.sql" >/dev/null 2>&1 || true
    wait "$c10_pid" || true
    c10_up 19552 "${c10_srv[@]}"
    c10_out=$(OPENSSL_CONF="$c10_c/aes256.cnf" c10_q 19552 "" "SELECT * FROM t WHERE id BETWEEN 60001 AND 61500;")
    wait "$c10_pid" || true
    [ "$(echo "$c10_out" | wc -l | tr -d ' ')" -eq 1500 ]
    [ "$(echo "$c10_out" | wc -c | tr -d ' ')" -gt 16384 ]
    [ "$(echo "$c10_out" | awk -F'|' '{s += $2} END {print s}')" -eq $((3 * 1500 * 1501 / 2)) ]

    # 2. name constraints of an intermediate CA: inside is accepted (over AES-256-GCM: the client's
    #    CertificateVerify covers a 48-octet transcript hash), outside the directoryName or in an excluded
    #    dNSName subtree is refused with bad_certificate
    c10_ca=("${c10_srv[@]}" --tls-client-ca "$c10_c/root.pem")
    c10_up 19553 "${c10_ca[@]}"
    [ "$(OPENSSL_CONF="$c10_c/aes256.cnf" c10_q 19553 "sslcert=$c10_c/inside.chain.pem sslkey=$c10_c/inside.key" "SELECT 601;")" = "601" ]
    wait "$c10_pid" || true
    c10_up 19554 "${c10_ca[@]}"
    c10_out=$(c10_q 19554 "sslcert=$c10_c/outside.chain.pem sslkey=$c10_c/outside.key" "SELECT 602;")
    c10_down
    [ "$c10_out" != "602" ]
    grep -qi "bad certificate\|alert\|SSL error\|closed" <<< "$c10_out"
    c10_up 19555 "${c10_ca[@]}"
    c10_out=$(c10_q 19555 "sslcert=$c10_c/excluded.chain.pem sslkey=$c10_c/excluded.key" "SELECT 603;")
    c10_down
    [ "$c10_out" != "603" ]
    # 3. name constraints of the anchor itself
    c10_up 19556 "${c10_srv[@]}" --tls-client-ca "$c10_c/ncroot.pem"
    [ "$(c10_q 19556 "sslcert=$c10_c/rin.pem sslkey=$c10_c/rin.key" "SELECT 604;")" = "604" ]
    wait "$c10_pid" || true
    c10_up 19557 "${c10_srv[@]}" --tls-client-ca "$c10_c/ncroot.pem"
    c10_out=$(c10_q 19557 "sslcert=$c10_c/rout.pem sslkey=$c10_c/rout.key" "SELECT 605;")
    c10_down
    [ "$c10_out" != "605" ]
    echo "✓ Test 62 (c10_tls): TLS_AES_256_GCM_SHA384 with psql (channel binding, a result over one record), name constraints of an intermediate CA and of the anchor (inside accepted, outside and excluded refused)"
else
    echo "- Test 62 (c10_tls) skipped: no PostgreSQL client or no openssl"
fi
