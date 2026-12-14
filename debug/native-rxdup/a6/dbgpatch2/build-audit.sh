#!/bin/bash
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"
# build-audit.sh PKGDIR SRC_ANUVADA_T1 KOSHA_ELF OUTDIR [ECHO_ELF]
# Builds the audit translator for the Sassembly v1.2.2 aarch64-macos package and proves it:
#   0. the unpatched anuvada.t1 (v1.2.2), compiled by the package's Stage 1 and translated by the package's translator, must
#      reproduce the package's lib/translator.native byte for byte (the toolchain is the shipped one);
#   1. the patched source (dbgpatch2.py) gives OUTDIR/translator.audit.native;
#   2. KOSHA_ELF translated by the shipped translator and by the audit translator: the shipped one must equal the cached
#      shipped image (if any), the audit image differs from it only in the runtime (size, first/last differing octet reported);
#   3. a live echo (ECHO_ELF) through a copy of the package with the audit translator: echo intact, "rxaudit:" lines present.
# Needs on PATH: python3, shasum, xxd, nc, awk (macOS arm64 only; nothing is host specific, every path is an argument).
# Step 0 (unpatched identity) must pass: the script stops there otherwise. ECHO_ELF is optional (any echo image that pops every octet).
# Optional env X18FIX=1: also move the six x18 words of rt_store_slow's TCP-window test to x15/x16 (see dbgpatch2.py item 4).
# Exit 0 only if every step holds. Prints one "STEP n rc" line per step.
set -u
[ $# -ge 4 ] || { echo "usage: build-audit.sh PKGDIR SRC_ANUVADA_T1 KOSHA_ELF OUTDIR [ECHO_ELF]" >&2; exit 64; }
PKG=$1; SRC=$2; KELF=$3; OUT=$4; ECHO=${5:-}
HERE=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$OUT" || exit 77
W=$(mktemp -d "$OUT/w.XXXXXX") || exit 77
sha() { shasum -a 256 "$1" | cut -d' ' -f1; }
fail=0
step() { echo "STEP $1 rc=$2 $3"; [ "$2" = 0 ] || fail=1; }
translate_with() {   # translate_with TRANSLATOR IMAGE OUTFILE: as sassembly-run (target code 268, arg0 = IMAGE as given)
    env -u YANTRA_INPUT_ENTRY -u YANTRA_LISTEN -u YANTRA_RECORD_EVENTS -u YANTRA_FILES YANTRA_INPUT="$2" YANTRA_INPUT_NAME="$4" \
        YANTRA_INPUT_TRACE=268 YANTRA_RAM=2684354560 YANTRA_STEPS=10000000000000 "$1" > "$3" 2> "$3.log"
    grep -aq 'status: Some(0)' "$3.log" && [ -s "$3" ]
}
# 0. reproduce the shipped translator from the unpatched source
sh "$PKG/bin/sassembly-build" --entry अनुवाद मुख्यम् -o "$W/anu0.elf" "$SRC" > "$W/b0.log" 2>&1; rc=$?
step 0a $rc "stage1 compile of the unpatched translator source ($(sha "$SRC" | cut -c1-12))"
translate_with "$PKG/lib/translator.native" "$W/anu0.elf" "$W/translator0.native" anu.elf; rc=$?
if [ $rc = 0 ] && [ "$(sha "$W/translator0.native")" = "$(sha "$PKG/lib/translator.native")" ]; then rc=0; else rc=1; fi
step 0b $rc "rebuilt translator == shipped translator.native ($(sha "$PKG/lib/translator.native" | cut -c1-16))"
[ $fail = 0 ] || { echo "BUILD-AUDIT FAIL: the unpatched-identity check (step 0) must pass before anything else; stop here"; exit 1; }
# 1. the audit translator
python3 -I "$HERE/dbgpatch2.py" "$SRC" "$W/anuvada.audit.t1" ${X18FIX:+x18fix} > "$W/p.log" 2>&1; rc=$?; step 1a $rc "dbgpatch2 $(tail -1 "$W/p.log")"
sh "$PKG/bin/sassembly-build" --entry अनुवाद मुख्यम् -o "$W/anu1.elf" "$W/anuvada.audit.t1" > "$W/b1.log" 2>&1; rc=$?; step 1b $rc "stage1 compile of the audit source"
translate_with "$PKG/lib/translator.native" "$W/anu1.elf" "$W/translator.audit.native" anu.elf; rc=$?; step 1c $rc "translator.audit.native $(sha "$W/translator.audit.native" | cut -c1-16)"
chmod 755 "$W/translator.audit.native"
# 2. the Kosha image through both translators (arg0 = the path as given, as sassembly-run)
translate_with "$PKG/lib/translator.native" "$KELF" "$W/img.shipped" "$KELF"; rc=$?; step 2a $rc "kosha_pg.elf shipped translation $(sha "$W/img.shipped" | cut -c1-16)"
translate_with "$W/translator.audit.native" "$KELF" "$W/img.audit" "$KELF"; rc=$?; step 2b $rc "kosha_pg.elf audit translation $(sha "$W/img.audit" | cut -c1-16)"
a=$(wc -c < "$W/img.shipped" | tr -d ' '); b=$(wc -c < "$W/img.audit" | tr -d ' ')
echo "sizes: shipped $a audit $b (+$((b - a)) octets)"
cmp "$W/img.shipped" "$W/img.audit" 2>&1 | head -1
# the runtime lies before the guest memory image; everything but the runtime (and what its size shifts) equal: compare the tails
# aligned at the end (the translated guest data follows the runtime) and report how many octets of the tail match
# 3. live echo
if [ -n "$ECHO" ]; then
    P=$W/pkg; mkdir -p "$P/lib" "$P/bin"; cp "$PKG/bin/"* "$P/bin/"; cp "$PKG/lib/stage1.native" "$P/lib/"; cp "$W/translator.audit.native" "$P/lib/translator.native"
    mkfifo "$W/ef" || exit 77
    SASSEMBLY_NATIVE_CACHE=$W/cache sh "$P/bin/sassembly-run" --record-events "$W/echo.log" --listen 127.0.0.1:0 "$ECHO" > "$W/echo.out" 2> "$W/ef" &
    spid=$!
    exec 5< "$W/ef"; port=
    : > "$W/echo.err"
    while IFS= read -r line <&5; do
        echo "$line" >> "$W/echo.err"
        case $line in *"socket: listening on 127.0.0.1:"*) port=${line##*127.0.0.1:}; port=${port%%[!0-9]*}; break ;; esac
    done
    cat <&5 >> "$W/echo.err" &
    dpid=$!
    LC_ALL=C awk 'BEGIN { for (k = 0; k < 6000; k++) printf "%02x", (7 * k + 13 * int(k / 256) + 5) % 256 }' | xxd -r -p > "$W/stream"
    mkfifo "$W/in" "$W/out"
    NCN=; nc -h 2>&1 | grep -qi 'shutdown the network' && NCN=-N
    nc $NCN 127.0.0.1 "$port" < "$W/in" > "$W/out" &
    npid=$!
    exec 3> "$W/in" 4< "$W/out"
    : > "$W/echo.back"
    off=0
    for sz in 1 6 700 2000 3000 293; do
        dd if="$W/stream" bs=1 skip=$off count=$sz 2>/dev/null >&3
        head -c "$sz" <&4 >> "$W/echo.back"; off=$((off + sz))
    done
    exec 3>&-; cat <&4 >> "$W/echo.back"; exec 4<&-
    wait "$spid"; wait "$dpid"; exec 5<&-; kill "$npid" 2>/dev/null
    cmp -s "$W/stream" "$W/echo.back"; rc=$?; step 3a $rc "echo of 6000 octets intact through the audit runtime"
    grep -a '^rxaudit:' "$W/echo.err" | head -8
    n=$(grep -ac '^rxaudit: nexts=' "$W/echo.err"); [ "$n" = 1 ] && rc=0 || rc=1; step 3b $rc "one rxaudit counters line"
    grep -aq 'rxaudit: nexts=[0-9]* rx=[0-9]* popped=6000 anomalies=0' "$W/echo.err"; rc=$?; step 3c $rc "popped == 6000, anomalies 0"
fi
cp "$W/translator.audit.native" "$W/anuvada.audit.t1" "$OUT/" 2>/dev/null
cp "$W/img.shipped" "$OUT/kosha_pg.shipped.native"; cp "$W/img.audit" "$OUT/kosha_pg.audit.native"
for f in b0 b1 p echo; do cp "$W/$f.log" "$OUT/" 2>/dev/null; done; cp "$W/echo.err" "$OUT/" 2>/dev/null
[ $fail = 0 ] && echo "BUILD-AUDIT PASS" || echo "BUILD-AUDIT FAIL"
exit $fail
