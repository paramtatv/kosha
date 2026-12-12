# Test group "s11_names" (v0.9.11): short names in the build copies change nothing in the image.
# tools/build/shake --short-names gives module-private routines, parameters and locals, and (v0.9.19, v0.9.20)
# the globals no other module uses bare, with their मण्डलॱनाम uses, short names in the copies sassembly-build
# compiles (it refuses the server image when the names it keeps pass a size it does not report). The CLI image
# is built from the same sources with and without short names: the two images must be the same octets, and
# quoted text (उक्तम् ... इति), comments and the originals must keep their names.
# Sourced by tests/run_tests.sh; uses TEST_DIR. No TCP ports.

S11_D="$TEST_DIR/s11_names"
mkdir -p "$S11_D"
S11_SRCS=(src/crc32c.t1 src/crypto.t1 src/ed25519.t1 src/btree.t1 src/locks.t1 src/security.t1 src/tde_admin.t1
    src/auth_catalog.t1 src/ha_raft.t1 src/complex_bench.t1 src/text_store.t1 src/vector_store.t1 src/graph_store.t1
    src/schema_catalog.t1 src/dyn_admin.t1 src/kosha.t1)
tools/build/shake --entry कोषः मुख्यम् --out "$S11_D/long" "${S11_SRCS[@]}" 2> "$S11_D/long.err"
tools/build/shake --short-names --entry कोषः मुख्यम् --out "$S11_D/short" "${S11_SRCS[@]}" 2> "$S11_D/short.err"
grep -q "short names for [1-9][0-9]* routines and [1-9][0-9]* parameters/locals, [1-9][0-9]* globals" "$S11_D/short.err"
S11_LONG=(); S11_SHORT=()
for s11_f in "${S11_SRCS[@]}"; do
    S11_LONG+=("$S11_D/long/$(basename "$s11_f")"); S11_SHORT+=("$S11_D/short/$(basename "$s11_f")")
done
# the copies differ (names were shortened) but have the same number of lines
if cmp -s "$S11_D/long/kosha.t1" "$S11_D/short/kosha.t1"; then
    echo "FAIL: --short-names renamed nothing in kosha.t1"; exit 1
fi
[ "$(wc -l < "$S11_D/long/kosha.t1")" -eq "$(wc -l < "$S11_D/short/kosha.t1")" ]
# quoted text keeps its words: every उक्तम् ... इति line of the long copy is in the short copy unchanged
python3 - "$S11_D/long" "$S11_D/short" <<'S11PY'
import re, sys, os
a, b = sys.argv[1], sys.argv[2]
bad = 0
for f in os.listdir(a):
    la = open(os.path.join(a, f), encoding='utf-8').read().split('\n')
    lb = open(os.path.join(b, f), encoding='utf-8').read().split('\n')
    for x, y in zip(la, lb):
        qa = re.findall(r'उक्तम् (.*?) इति', x.split('॰')[0])
        qb = re.findall(r'उक्तम् (.*?) इति', y.split('॰')[0])
        if qa != qb:
            bad += 1
        ca = x[x.index('॰'):] if '॰' in x else ''
        cb = y[y.index('॰'):] if '॰' in y else ''
        if ca != cb:
            bad += 1
sys.exit(1 if bad else 0)
S11PY
sassembly-build --entry कोषः मुख्यम् -o "$S11_D/long.elf" "${S11_LONG[@]}" 2> "$S11_D/long.build"
sassembly-build --entry कोषः मुख्यम् -o "$S11_D/short.elf" "${S11_SHORT[@]}" 2> "$S11_D/short.build"
cmp "$S11_D/long.elf" "$S11_D/short.elf"
# the server image of this tree is built with short names (Makefile) and is the committed one
grep -q -- '--short-names --entry पोजालम् मुख्यम्' Makefile
# the build step is a Sassembly program: the committed build/shake.elf is what tools/build/shake.t1 compiles to,
# and the build calls no Python
sassembly-build --entry झटकः मुख्यम् -o "$S11_D/shake.elf" tools/build/shake.t1 2> "$S11_D/shake.build"
cmp "$S11_D/shake.elf" build/shake.elf
if grep -n 'python' Makefile; then echo "FAIL: the Makefile calls Python"; exit 1; fi
echo "✓ Test 68 (s11_names): the CLI image built with and without short names is the same octets ($(wc -c < "$S11_D/short.elf" | tr -d ' ') octets); quoted text and comments keep their words; the server is built with short names; build/shake.elf matches tools/build/shake.t1 and the build calls no Python"
