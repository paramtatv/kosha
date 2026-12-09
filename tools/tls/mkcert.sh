#!/bin/sh
# Makes the three files the TLS module needs, in DIR:
#   tls_cert     self-signed certificate (DER), subject and subjectAltName = HOST
#   tls_seed     the 32-octet private key: the Ed25519 seed (the last 32 octets of the PKCS#8 DER key), or
#                for KIND ecdsa the P-256 private scalar, big-endian
#   tls_entropy  32 random octets
# plus cert.pem / key.pem for clients and inspection.
#   usage: mkcert.sh DIR [HOST] [openssl] [KIND]        KIND: ed25519 (default) or ecdsa (P-256, signed with SHA-256)
set -eu
DIR=${1:?usage: mkcert.sh DIR [HOST] [openssl-binary] [ed25519|ecdsa]}
HOST=${2:-localhost}
OPENSSL=${3:-openssl}
KIND=${4:-ed25519}
mkdir -p "$DIR"
umask 077
case "$KIND" in
    ed25519) KEYARGS="-newkey ed25519" ;;
    ecdsa)   KEYARGS="-newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -sha256" ;;
    *) echo "mkcert: KIND must be ed25519 or ecdsa" >&2; exit 2 ;;
esac
# shellcheck disable=SC2086
"$OPENSSL" req -x509 $KEYARGS -nodes -days 365 -subj "/CN=$HOST" \
    -addext "subjectAltName=DNS:$HOST,IP:127.0.0.1" -addext "basicConstraints=critical,CA:FALSE" \
    -keyout "$DIR/key.pem" -out "$DIR/cert.pem" 2>/dev/null
"$OPENSSL" x509 -in "$DIR/cert.pem" -outform DER -out "$DIR/tls_cert"
"$OPENSSL" pkey -in "$DIR/key.pem" -outform DER -out "$DIR/key.der"
if [ "$KIND" = ed25519 ]; then
    [ "$(wc -c < "$DIR/key.der" | tr -d ' ')" = 48 ] || { echo "mkcert: unexpected Ed25519 PKCS#8 length" >&2; exit 1; }
    tail -c 32 "$DIR/key.der" > "$DIR/tls_seed"
else
    # PKCS#8 wraps the SEC1 structure  SEQUENCE { INTEGER 1, OCTET STRING (32) private key, ... }
    HEX=$(od -An -v -tx1 "$DIR/key.der" | tr -d ' \n' | sed -n 's/.*0201010420\([0-9a-f]\{64\}\).*/\1/p')
    [ "${#HEX}" = 64 ] || { echo "mkcert: could not find the P-256 private key in the PKCS#8 structure" >&2; exit 1; }
    if command -v xxd >/dev/null 2>&1; then printf '%s' "$HEX" | xxd -r -p > "$DIR/tls_seed"
    else perl -e 'print pack("H*", shift)' "$HEX" > "$DIR/tls_seed"; fi
    [ "$(wc -c < "$DIR/tls_seed" | tr -d ' ')" = 32 ] || { echo "mkcert: unexpected P-256 key length" >&2; exit 1; }
fi
rm -f "$DIR/key.der"
head -c 32 /dev/urandom > "$DIR/tls_entropy"
echo "mkcert: wrote tls_cert ($(wc -c < "$DIR/tls_cert" | tr -d ' ') octets, $KIND), tls_seed, tls_entropy, cert.pem, key.pem in $DIR"
