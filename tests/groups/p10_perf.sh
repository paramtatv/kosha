# Test group "p10_perf" (sourced from tests/run_tests.sh; uses TEST_DIR; no TCP ports).
# v0.9.10: keyed writes. A commit of several files in an encrypted directory goes through a sealed journal
# ("KOSHAJS2": each image is encrypted once, and the same octets go into the journal and into the file), and
# the CLI checkpoint does not encrypt and write the index or department file again when the image on disk
# already holds the same content. Rows, outputs and the emptied journal must be as without a key.

P10_DIR="$TEST_DIR/p10_perf"
mkdir -p "$P10_DIR/plain" "$P10_DIR/keyed"
p10_cli() { local p10_d="$1"; shift; YANTRA_STEPS=4000000000 YANTRA_FILES="$p10_d" sassembly-run build/kosha_t1.elf "$@" 2>&1; }

p10_cli "$P10_DIR/keyed" tde-init 303132333435363738393a3b3c3d3e3f404142434445464748494a4b4c4d4e4f > /dev/null
for p10_d in "$P10_DIR/plain" "$P10_DIR/keyed"; do
    p10_cli "$p10_d" insert 101 5 1 > /dev/null
    p10_cli "$p10_d" insert 102 6 2 > /dev/null
done

# 1. A commit of several files with a key leaves the journal emptied (an encrypted empty image, 64 octets)
p10_cli "$P10_DIR/keyed" insert 103 7 3 > "$P10_DIR/k_ins.out"
[ "$(wc -c < "$P10_DIR/keyed/कोषदैनिकी" | tr -d ' ')" -eq 64 ]
[ "$(head -c 8 "$P10_DIR/keyed/कोषसूची")" = "KOSHATDE" ]

# 2. The department file is unchanged by an insert: with a key it is no longer encrypted and written again
p10_dep_before="$(shasum -a 256 "$P10_DIR/keyed/कोषविभागः" | cut -c1-64)"
p10_idx_before="$(shasum -a 256 "$P10_DIR/keyed/कोषवृक्षः" | cut -c1-64)"
p10_cli "$P10_DIR/keyed" insert 104 8 1 > /dev/null
[ "$(shasum -a 256 "$P10_DIR/keyed/कोषविभागः" | cut -c1-64)" = "$p10_dep_before" ]
[ "$(shasum -a 256 "$P10_DIR/keyed/कोषवृक्षः" | cut -c1-64)" != "$p10_idx_before" ]

# 3. The same commands without a key give the same rows; the encrypted index and department files still open
p10_cli "$P10_DIR/plain" insert 103 7 3 > "$P10_DIR/p_ins.out"
p10_cli "$P10_DIR/plain" insert 104 8 1 > /dev/null
cmp -s "$P10_DIR/p_ins.out" "$P10_DIR/k_ins.out"
p10_cli "$P10_DIR/plain" select 0 > "$P10_DIR/p_sel.out"
p10_cli "$P10_DIR/keyed" select 0 > "$P10_DIR/k_sel.out"
grep -q "पङ्क्तिगणः 4 | योगफलम् 26" "$P10_DIR/k_sel.out"
cmp -s "$P10_DIR/p_sel.out" "$P10_DIR/k_sel.out"
p10_cli "$P10_DIR/keyed" tde-status > "$P10_DIR/k_status.out"
grep -q "गुप्तपत्रम् | कोषवृक्षः | 2" "$P10_DIR/k_status.out"
grep -q "गुप्तपत्रम् | कोषविभागः | 2" "$P10_DIR/k_status.out"
grep -q "| दोषाः 0" "$P10_DIR/k_status.out"
echo "✓ Test 64 (p10_perf): keyed multi-file commits through the sealed KOSHAJS2 journal give the same rows and outputs as without a key, the journal is emptied, and unchanged index/department images are not written again"
