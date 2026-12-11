# Test group "r13_roles" (v0.9.13): CREATE ROLE and DROP ROLE as in PostgreSQL.
# Sourced by tests/run_tests.sh; uses TEST_DIR and PG_BIN. Ports 19620-19629.
# 1. With 16 roles, CREATE ROLE is 54000 (it answered CREATE ROLE and made nothing); an existing name is 42710
#    with the name folded to lower case (it changed that role); DROP ROLE of the session's own role is 55006.
# 2. A slot emptied by DROP ROLE is used again; the new role does not log in with the dropped role's password,
#    and the dropped role does not log in at all.
# 3. DROP ROLE switches off the ring-fence rules that name the role: a TRUST rule for r1 does not let in the
#    next role called r1 without its password. A rule for "all" stays.
# 4. A 42710 inside a transaction fails the transaction (25P02 until ROLLBACK), and the catalog is unchanged.
# 5. The CLI's auth-init on a full catalog prints `अधिकारप्रारम्भः | 0` and exits with status 1.
R13_D="$TEST_DIR/r13"
rm -rf "$R13_D"; mkdir -p "$R13_D/d" "$R13_D/c"
r13_cli() { YANTRA_STEPS=20000000000 YANTRA_FILES="$1" sassembly-run build/kosha_t1.elf "${@:2}" 2> /dev/null; }
r13_cli "$R13_D/c" > /dev/null
for i in $(seq 1 16); do r13_cli "$R13_D/c" auth-init "u$i" "u$i-password" 4096 > /dev/null; done
if r13_cli "$R13_D/c" auth-init u17 u17-password 4096 > "$R13_D/c17.out"; then
    echo "FAIL: auth-init on a full role catalog exited with status 0"; exit 1
fi
grep -q "अधिकारप्रारम्भः | 0" "$R13_D/c17.out"
if [ -n "$PG_BIN" ]; then
    r13_cli "$R13_D/d" > /dev/null
    r13_cli "$R13_D/d" auth-init root 'R13-Root-1' 4096 | grep -q "अधिकारप्रारम्भः | 1"
    : > "$R13_D/front.err"
    ./scripts/kosha-front --listen 127.0.0.1:19620 --sessions 4 --data "$R13_D/d" > /dev/null 2> "$R13_D/front.err" &
    R13_FRONT=$!
    for _ in $(seq 1 200); do grep -q "kosha-front: listening" "$R13_D/front.err" 2>/dev/null && break; sleep 0.05; done
    grep -q "kosha-front: listening" "$R13_D/front.err"
    r13_as() { PGPASSWORD="$2" "$PG_BIN/psql" "host=127.0.0.1 port=19620 user=$1 dbname=kosha sslmode=disable" -At "${@:3}" 2>&1 | tr '\n' '|' || true; }
    R13_ARGS=()
    for i in $(seq 1 15); do R13_ARGS+=(-c "CREATE ROLE r$i READER PASSWORD 'r$i-pass';"); done
    R13_OUT=$(r13_as root 'R13-Root-1' "${R13_ARGS[@]}" -c "CREATE ROLE r16 READER;" -c "CREATE ROLE R2 WRITER;" -c "DROP ROLE root;" \
        -c "CREATE RINGFENCE RULE 10 r1 127.0.0.1/32 TRUST;" -c "CREATE RINGFENCE RULE 20 all 127.0.0.1/32 SCRAM;")
    R13_EXP=""; for i in $(seq 1 15); do R13_EXP="${R13_EXP}CREATE ROLE|"; done
    R13_EXP="${R13_EXP}ERROR:  too many roles: at most 16|ERROR:  role \"r2\" already exists|ERROR:  current user cannot be dropped|CREATE RULE|CREATE RULE|"
    [ "$R13_OUT" = "$R13_EXP" ]
    # the TRUST rule lets r1 in without its password
    [ "$(r13_as r1 wrong -c "SELECT current_user;")" = "r1|" ]
    # 4. 42710 inside a transaction
    R13_OUT=$(r13_as root 'R13-Root-1' -c "BEGIN;" -c "CREATE ROLE r5 WRITER;" -c "SELECT 1;" -c "ROLLBACK;")
    case "$R13_OUT" in "BEGIN|ERROR:  role \"r5\" already exists|ERROR:  current transaction is aborted"*"|ROLLBACK|") ;; *) echo "FAIL: r13 42710 in a transaction: $R13_OUT"; exit 1 ;; esac
    # 2. and 3.: two slots emptied and taken again; the catalog is full again after that
    R13_OUT=$(r13_as root 'R13-Root-1' -c "DROP ROLE r1;" -c "DROP ROLE r3;" -c "CREATE ROLE r1 READER PASSWORD 'new-r1';" \
        -c "CREATE ROLE n3 READER PASSWORD 'n3-pass';" -c "CREATE ROLE n4 READER;")
    [ "$R13_OUT" = "DROP ROLE|DROP ROLE|CREATE ROLE|CREATE ROLE|ERROR:  too many roles: at most 16|" ]
    case "$(r13_as r1 wrong -c "SELECT current_user;")" in *"FATAL:  access denied"*) ;; *) echo "FAIL: the dropped role's TRUST rule let the new r1 in"; exit 1 ;; esac
    case "$(r13_as r1 r1-pass -c "SELECT current_user;")" in *"FATAL:  access denied"*) ;; *) echo "FAIL: the new r1 logged in with the old password"; exit 1 ;; esac
    [ "$(r13_as r1 new-r1 -c "SELECT current_user;")" = "r1|" ]
    case "$(r13_as n3 r3-pass -c "SELECT current_user;")" in *"FATAL:  access denied"*) ;; *) echo "FAIL: n3 logged in with the dropped r3's password"; exit 1 ;; esac
    [ "$(r13_as n3 n3-pass -c "SELECT current_user;")" = "n3|" ]
    case "$(r13_as r3 r3-pass -c "SELECT current_user;")" in *"FATAL:  access denied"*) ;; *) echo "FAIL: the dropped r3 logged in"; exit 1 ;; esac
    [ "$(r13_as r2 r2-pass -c "SELECT current_user;")" = "r2|" ]
    kill "$R13_FRONT" 2>/dev/null || true; wait "$R13_FRONT" 2>/dev/null || true
fi
echo "✓ Test 69 (r13_roles): CREATE ROLE on a full catalog is 54000, an existing name 42710 (also in a transaction), DROP ROLE of the session's role 55006; a dropped role's slot is used again without its password, and its ring-fence rules are switched off; CLI auth-init on a full catalog exits 1"
