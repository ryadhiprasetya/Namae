#!/bin/bash
# One-time setup (install.sh runs it for you): creates a personal code-signing certificate,
# "namae Local Signing", in your login keychain. Namae is signed with it, so macOS
# recognises every new build as the same app and keeps its Accessibility permission.
# Without it, each update looks like a new app and the permission has to be given again.
#
# The certificate is self-made and only used on this Mac. It is not trusted system-wide
# and needs no admin password. Remove it any time with:
#   security delete-identity -c "namae Local Signing"
set -euo pipefail

NAME="namae Local Signing"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# Ask codesign itself. `security find-identity -v -p codesigning` does NOT list a self-signed
# certificate as a valid identity, so it would make us recreate the cert on every install.
[ "$(id -u)" -ne 0 ] || { echo "Run this setup without sudo."; exit 1; }

printf 'int main(void){return 0;}' > "$TMP/t.c"
if ! xcrun clang "$TMP/t.c" -o "$TMP/t"; then
  echo "Could not compile the signing test binary (are the Command Line Tools installed?)."
  exit 1
fi
can_sign() {
  codesign --force --sign "$NAME" "$TMP/t" >/dev/null 2>&1 &&
    codesign -dr - "$TMP/t" 2>/dev/null | grep -q 'certificate leaf'
}

# Collect every certificate whose name matches (case-insensitively, as the keychain does).
# More than one match makes codesign fail with "ambiguous", and a lone cert without its
# private key can never sign at all. Both cases need a clean rebuild.
hashes="$(security find-certificate -a -c "$NAME" -Z "$KEYCHAIN" 2>/dev/null | sed -n 's/^ *SHA-1 hash: //p' || true)"
count="$(printf '%s\n' "$hashes" | grep -c . || true)"

if [ "$count" -eq 1 ] && can_sign; then
  echo "\"$NAME\" already exists and can sign. Nothing to do."
  exit 0
fi

# Build and validate the replacement identity BEFORE deleting anything: if generation fails,
# the (possibly still usable) old certificate must survive untouched.
cat > "$TMP/cert.cnf" <<EOF
[req]
distinguished_name = dn
prompt = no
x509_extensions = ext
[dn]
CN = $NAME
[ext]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
subjectKeyIdentifier = hash
EOF

if ! /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 7300 \
      -keyout "$TMP/key.pem" -out "$TMP/cert.pem" -config "$TMP/cert.cnf" >/dev/null 2>"$TMP/openssl.err"; then
  echo "Generating the signing certificate failed:" >&2
  cat "$TMP/openssl.err" >&2
  exit 1
fi
PASS="$(/usr/bin/openssl rand -hex 16)"
export PASS
if ! /usr/bin/openssl pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" -name "$NAME" \
      -out "$TMP/identity.p12" -passout env:PASS >/dev/null 2>"$TMP/openssl.err"; then
  echo "Packaging the signing certificate failed:" >&2
  cat "$TMP/openssl.err" >&2
  exit 1
fi

# Replacement is ready: now remove the old/duplicate identities, then import the new one.
if [ "$count" -gt 0 ]; then
  echo "Removing old or duplicate \"$NAME\" certificate(s)…"
  while IFS= read -r h; do
    if [ -n "$h" ]; then security delete-identity -Z "$h" "$KEYCHAIN" || true; fi
  done <<< "$hashes"
fi
# Only Apple's codesign tool may use the key.
if ! security import "$TMP/identity.p12" -k "$KEYCHAIN" -P "$PASS" -T /usr/bin/codesign; then
  echo "Importing the signing certificate failed (see above)."
  exit 1
fi
unset PASS

# If macOS asks whether codesign may use the key, enter your Mac password and click
# "Always Allow" (it won't ask again).
if can_sign; then
  echo "Created \"$NAME\" in your login keychain."
else
  echo "The certificate was created but signing with it failed. To see why, run:"
  echo "  codesign --force --verbose=4 --sign \"$NAME\" /path/to/app"
  exit 1
fi
