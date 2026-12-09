#!/bin/sh
# Makes the three files the TLS module needs, in DIR:
#   tls_cert     self-signed Ed25519 certificate (DER), subject and subjectAltName = HOST
#   tls_seed     the 32-octet Ed25519 private seed (the last 32 octets of the PKCS#8 DER key)
#   tls_entropy  32 random octets
# plus cert.pem / key.pem for clients and inspection.   usage: mkcert.sh DIR [HOST] [openssl]
set -eu
DIR=${1:?usage: mkcert.sh DIR [HOST] [openssl-binary]}
HOST=${2:-localhost}
OPENSSL=${3:-openssl}
mkdir -p "$DIR"
umask 077
"$OPENSSL" req -x509 -newkey ed25519 -nodes -days 365 -subj "/CN=$HOST" \
    -addext "subjectAltName=DNS:$HOST,IP:127.0.0.1" -addext "basicConstraints=critical,CA:FALSE" \
    -keyout "$DIR/key.pem" -out "$DIR/cert.pem" 2>/dev/null
"$OPENSSL" x509 -in "$DIR/cert.pem" -outform DER -out "$DIR/tls_cert"
"$OPENSSL" pkey -in "$DIR/key.pem" -outform DER -out "$DIR/key.der"
[ "$(wc -c < "$DIR/key.der" | tr -d ' ')" = 48 ] || { echo "mkcert: unexpected Ed25519 PKCS#8 length" >&2; exit 1; }
tail -c 32 "$DIR/key.der" > "$DIR/tls_seed"
rm -f "$DIR/key.der"
head -c 32 /dev/urandom > "$DIR/tls_entropy"
echo "mkcert: wrote tls_cert ($(wc -c < "$DIR/tls_cert" | tr -d ' ') octets), tls_seed, tls_entropy, cert.pem, key.pem in $DIR"
