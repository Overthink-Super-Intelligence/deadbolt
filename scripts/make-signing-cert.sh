#!/bin/bash
# Makes a self-signed code-signing certificate, "Deadbolt Local Signing", in your login
# keychain. build.sh signs with it when it exists, so macOS keeps the Accessibility and
# Automation permissions you gave Deadbolt across rebuilds. It is only for builds on this
# Mac: it isn't trusted by anyone else and doesn't replace an Apple Developer ID.
set -euo pipefail
NAME="Deadbolt Local Signing"
if security find-identity -p codesigning | grep -q "\"$NAME\""; then
  echo "\"$NAME\" already exists."; exit 0
fi
dir="$(mktemp -d)"; trap 'rm -rf "$dir"' EXIT
cat > "$dir/cfg" <<CFG
[req]
distinguished_name=dn
prompt=no
x509_extensions=ext
[dn]
CN=$NAME
[ext]
basicConstraints=critical,CA:false
keyUsage=critical,digitalSignature
extendedKeyUsage=critical,codeSigning
CFG
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -keyout "$dir/key.pem" -out "$dir/cert.pem" \
  -days 3650 -config "$dir/cfg" 2>/dev/null
pass="$(/usr/bin/openssl rand -hex 12)"
/usr/bin/openssl pkcs12 -export -inkey "$dir/key.pem" -in "$dir/cert.pem" -out "$dir/id.p12" \
  -passout "pass:$pass" -name "$NAME" 2>/dev/null
security import "$dir/id.p12" -k "$HOME/Library/Keychains/login.keychain-db" -P "$pass" -T /usr/bin/codesign
echo "Made \"$NAME\". Rebuild and reinstall, then allow Deadbolt's permissions one last time."
