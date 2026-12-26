#!/usr/bin/env bash
set -euo pipefail

IDENTITY_NAME="Rama File Browser Local Development"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

for tool in openssl security; do
  command -v "$tool" >/dev/null 2>&1 || {
    echo "error: $tool is required" >&2
    exit 1
  }
done

IDENTITIES="$(security find-identity -v -p codesigning "$KEYCHAIN" 2>/dev/null || true)"
if grep -Fq "\"$IDENTITY_NAME\"" <<< "$IDENTITIES"; then
  echo "Signing identity is already installed: $IDENTITY_NAME"
  exit 0
fi

TEMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/rbwm-signing.XXXXXX")"
CERT_FILE="$TEMP_DIR/certificate.pem"
KEY_FILE="$TEMP_DIR/private-key.pem"
P12_FILE="$TEMP_DIR/identity.p12"
PASSWORD_FILE="$TEMP_DIR/password.txt"
trap 'rm -f "$CERT_FILE" "$KEY_FILE" "$P12_FILE" "$PASSWORD_FILE"; rmdir "$TEMP_DIR"' EXIT

openssl req \
  -x509 \
  -newkey rsa:2048 \
  -sha256 \
  -nodes \
  -days 3650 \
  -keyout "$KEY_FILE" \
  -out "$CERT_FILE" \
  -subj "/CN=$IDENTITY_NAME/O=Rama File Browser" \
  -addext "basicConstraints=critical,CA:TRUE" \
  -addext "keyUsage=critical,digitalSignature,keyCertSign,cRLSign" \
  -addext "extendedKeyUsage=codeSigning"

openssl rand -base64 32 > "$PASSWORD_FILE"
openssl pkcs12 \
  -export \
  -out "$P12_FILE" \
  -inkey "$KEY_FILE" \
  -in "$CERT_FILE" \
  -name "$IDENTITY_NAME" \
  -passout "file:$PASSWORD_FILE"

security import "$P12_FILE" \
  -k "$KEYCHAIN" \
  -P "$(cat "$PASSWORD_FILE")" \
  -T /usr/bin/codesign \
  -T /usr/bin/security
security add-trusted-cert \
  -r trustRoot \
  -p codeSign \
  -k "$KEYCHAIN" \
  "$CERT_FILE"

IDENTITIES="$(security find-identity -v -p codesigning "$KEYCHAIN" 2>/dev/null || true)"
if ! grep -Fq "\"$IDENTITY_NAME\"" <<< "$IDENTITIES"; then
  echo "error: signing identity was imported but is not valid for code signing" >&2
  exit 1
fi

echo "Installed local signing identity: $IDENTITY_NAME"
