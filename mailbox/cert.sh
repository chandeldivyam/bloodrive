#!/bin/bash
# cert.sh DIR: a certificate for the made-up mail server.
mkdir -p "$1" && cd "$1" || exit 1
cat > ca.cnf <<'EOF'
[req]
distinguished_name=dn
x509_extensions=ext
prompt=no
[dn]
CN=mail.example.com
[ext]
subjectAltName=DNS:mail.example.com,DNS:imap.example.com,DNS:smtp.example.com,DNS:example.com,DNS:localhost,IP:127.0.0.1
basicConstraints=critical,CA:TRUE
keyUsage=critical,digitalSignature,keyEncipherment,keyCertSign
extendedKeyUsage=serverAuth
EOF
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 90 -config ca.cnf -keyout key.pem -out cert.pem 2>/dev/null
