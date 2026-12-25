#!/bin/bash
# Run once per developer Mac: makes the self-signed certificate and the update key.
# Both stay in the keychain. macOS remembers the Screen Recording permission by this certificate,
# so every release has to be signed with the same one.
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/signing-env.sh
if [ -f "$KEYCHAIN" ]; then echo "Certificate: already there"; else
  tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT; chmod 700 "$tmp"
  pass=$(openssl rand -hex 24)
  openssl req -x509 -newkey rsa:3072 -nodes -days 7300 -keyout "$tmp/k.pem" -out "$tmp/c.pem" -subj "/CN=$IDENTITY" \
    -addext "keyUsage=critical,digitalSignature" -addext "extendedKeyUsage=critical,codeSigning" -addext "basicConstraints=critical,CA:false" 2>/dev/null
  # The keychain cannot read the newer default encryption of OpenSSL 3.
  legacy=(); openssl pkcs12 -help 2>&1 | grep -q -- -legacy && legacy=(-legacy)
  openssl pkcs12 -export "${legacy[@]}" -inkey "$tmp/k.pem" -in "$tmp/c.pem" -out "$tmp/i.p12" -passout "pass:$pass" -name "$IDENTITY"
  security create-keychain -p "$pass" "$KEYCHAIN"
  security set-keychain-settings "$KEYCHAIN"
  security import "$tmp/i.p12" -k "$KEYCHAIN" -P "$pass" -T /usr/bin/codesign >/dev/null
  security set-key-partition-list -S apple-tool:,apple: -s -k "$pass" "$KEYCHAIN" >/dev/null
  security add-generic-password -a "$USER" -s "$SECRET" -w "$pass" -T /usr/bin/security -U
  echo "Certificate: made"
fi
"$SPARKLE/generate_keys" --account snapuma >/dev/null
echo "Update key: $("$SPARKLE/generate_keys" --account snapuma -p)"
