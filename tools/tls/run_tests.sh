#!/bin/sh
# Builds and runs every test of the TLS 1.3 module in a work directory (nothing is written into the repo).
#   usage: tools/tls/run_tests.sh WORKDIR [BASE_PORT] [openssl-binary]
# Steps: generator reproduces src/tls13.t1; published vectors (16 programs, a single one is too large for
# Stage 1); the 1,000-iteration X25519 vector (native run); equal instruction count of X25519 for different
# scalars and of the P-256 fixed-base multiplication for k = 1 and k = n - 1; live handshakes against
# Python ssl and openssl s_client (HelloRetryRequest, ECDSA P-256 certificate, client certificates).
# The live tests use 48 ports from BASE_PORT, in turn. Exit status 0 only if all pass.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
W=${1:?usage: run_tests.sh WORKDIR [BASE_PORT] [openssl-binary]}
PORT=${2:-16500}
NP=16
OPENSSL=${3:-openssl}
export PYTHONDONTWRITEBYTECODE=1
mkdir -p "$W/files"
SRCS="$ROOT/src/crypto.t1 $ROOT/src/ed25519.t1 $ROOT/src/tls13.t1"
fail=0
build() { sassembly-build --entry "$1" मुख्यम् -o "$2" $SRCS "$3" > "$W/build.log" 2>&1 || { echo "FAIL build of $3"; tail -3 "$W/build.log"; exit 1; }; }
steps() { YANTRA_STEPS=4000000000 yantra-run --files "$W/files" "$1" 2>&1 | awk '/^steps:/{print $2}'; }

python3 "$HERE/gen.py" --check "$ROOT/src/tls13.t1" && echo "PASS  gen.py reproduces src/tls13.t1 byte for byte" || { echo "FAIL  src/tls13.t1 differs from the generator output"; fail=1; }

for k in $(seq 1 $NP); do
    python3 "$HERE/mktest.py" "$W/vec$k.t1" all $k/$NP
    build गुप्तवाहपरीक्षा "$W/vec$k.elf" "$W/vec$k.t1"
    YANTRA_STEPS=4000000000 yantra-run --files "$W/files" "$W/vec$k.elf" > "$W/vec$k.out" 2> "$W/vec$k.err" || true
    while read -r no label <&3 && read -r no2 verdict <&4; do
        echo "$verdict  vectors $k/$NP #$no $label"
        [ "$no" = "$no2" ] && [ "$verdict" = PASS ] || fail=1
    done 3< "$W/vec$k.t1.labels" 4< "$W/vec$k.out"
    tot=$(grep -a "^TOTAL" "$W/vec$k.out" || echo "TOTAL missing")
    want=$(wc -l < "$W/vec$k.t1.labels" | tr -d ' ')
    [ "$tot" = "TOTAL $(printf %02d "$want")/$(printf %02d "$want")" ] || { echo "FAIL  vector program $k: $tot (expected $want checks)"; fail=1; }
done

python3 "$HERE/mktest.py" "$W/x1000.t1" x25519-1000
build गुप्तवाहपरीक्षा "$W/x1000.elf" "$W/x1000.t1"
if YANTRA_STEPS=100000000000 YANTRA_FILES="$W/files" sassembly-run "$W/x1000.elf" 2>/dev/null | grep -aq "^01 PASS"; then echo "PASS  x25519 rfc7748 5.2 after 1,000 iterations (native run)"; else echo "FAIL  x25519 1,000 iterations"; fail=1; fi

for m in a b; do python3 "$HERE/mktest.py" "$W/x$m.t1" x25519-$m; build गुप्तवाहपरीक्षा "$W/x$m.elf" "$W/x$m.t1"; done
sa=$(steps "$W/xa.elf"); sb=$(steps "$W/xb.elf")
if [ -n "$sa" ] && [ "$sa" = "$sb" ]; then echo "PASS  x25519 executes the same number of instructions for scalar 00..00 and ff..ff ($sa)"; else echo "FAIL  x25519 instruction counts differ: $sa vs $sb"; fail=1; fi

for m in a b; do python3 "$HERE/mktest.py" "$W/e$m.t1" ecmul-$m; build गुप्तवाहपरीक्षा "$W/e$m.elf" "$W/e$m.t1"; done
sa=$(steps "$W/ea.elf"); sb=$(steps "$W/eb.elf")
if [ -n "$sa" ] && [ "$sa" = "$sb" ]; then echo "PASS  P-256 fixed-base multiplication executes the same number of instructions for k = 1 and k = n - 1 ($sa)"; else echo "FAIL  P-256 instruction counts differ: $sa vs $sb"; fail=1; fi

for m in gseal1k gseal1k-b; do python3 "$HERE/mktest.py" "$W/$m.t1" $m; build गुप्तवाहपरीक्षा "$W/$m.elf" "$W/$m.t1"; done
sa=$(steps "$W/gseal1k.elf"); sb=$(steps "$W/gseal1k-b.elf")
if [ -n "$sa" ] && [ "$sa" = "$sb" ]; then echo "PASS  AES-128-GCM seals 1,024 octets in the same number of instructions for two different keys and plaintexts ($sa)"; else echo "FAIL  AES-128-GCM instruction counts differ: $sa vs $sb"; fail=1; fi

build गुप्तवाहसेवकः "$W/echo.elf" "$HERE/echo_server.t1"
[ -s "$W/files/tls_cert" ] || "$HERE/mkcert.sh" "$W/files" localhost "$OPENSSL" > /dev/null
python3 "$HERE/live_test.py" "$W/echo.elf" "$W/files" "$PORT" "$OPENSSL" || fail=1

[ "$fail" = 0 ] && echo "ALL TLS MODULE TESTS PASSED" || echo "SOME TLS MODULE TESTS FAILED"
exit $fail
