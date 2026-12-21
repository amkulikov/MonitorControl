#!/usr/bin/env bash
set -euo pipefail

CERT_NAME="${LOCAL_CODESIGN_CERT:-Personal macOS Local}"
REPO="amkulikov/MonitorControl"
DOWNLOAD_URL="https://github.com/${REPO}/releases/latest/download/MonitorControl.zip"
KEYCHAIN="${HOME}/Library/Keychains/login.keychain-db"
APP_DST="/Applications/MonitorControl.app"

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

log() {
  printf '[install_personal] %s\n' "$*"
}

fail() {
  printf '[install_personal] ERROR: %s\n' "$*" >&2
  exit 1
}

if [[ "$(uname -s)" != "Darwin" ]]; then
  fail "This installer only supports macOS."
fi

for cmd in curl ditto xattr security codesign /usr/bin/openssl; do
  command -v "$cmd" >/dev/null 2>&1 || fail "Required command not found: $cmd"
done

if [[ ! -f "$KEYCHAIN" ]]; then
  fail "Login keychain not found at $KEYCHAIN"
fi

if [[ ! -w "/Applications" ]]; then
  fail "/Applications is not writable by user $(id -un)."
fi

find_valid_identity() {
  security find-identity -v -p codesigning "$KEYCHAIN" 2>/dev/null \
    | awk -v target="\"${CERT_NAME}\"" 'index($0, target) { print $2; exit }'
}

ensure_codesign_identity() {
  local sha
  sha="$(find_valid_identity || true)"
  if [[ -n "$sha" ]]; then
    log "Reusing existing code signing certificate: ${CERT_NAME} (${sha})"
    SIGN_IDENTITY="$sha"
    return 0
  fi

  local existing_untrusted
  existing_untrusted="$(security find-identity -p codesigning "$KEYCHAIN" 2>/dev/null \
    | awk -v target="\"${CERT_NAME}\"" 'index($0, target) { print $2; exit }' || true)"

  if [[ -n "$existing_untrusted" ]]; then
    log "Certificate '${CERT_NAME}' exists in login keychain but is not yet trusted for code signing."
    log "Adding user trust setting (macOS may prompt for your login password / Touch ID)..."
    local existing_pem="${TMP_DIR}/existing_cert.pem"
    security find-certificate -c "$CERT_NAME" -p "$KEYCHAIN" > "$existing_pem"
    security add-trusted-cert -r trustRoot -p codeSign -k "$KEYCHAIN" "$existing_pem"
    sha="$(find_valid_identity || true)"
    if [[ -n "$sha" ]]; then
      SIGN_IDENTITY="$sha"
      return 0
    fi
    fail "Certificate '${CERT_NAME}' is still not valid for code signing after updating trust."
  fi

  log "Creating self-signed code signing certificate: ${CERT_NAME}"
  local cnf_file="${TMP_DIR}/codesign.cnf"
  local key_file="${TMP_DIR}/codesign.key"
  local crt_file="${TMP_DIR}/codesign.crt"
  local p12_file="${TMP_DIR}/codesign.p12"
  local pass_file="${TMP_DIR}/p12.pass"
  local p12_pass

  p12_pass="$(/usr/bin/openssl rand -hex 16)"
  printf '%s' "$p12_pass" > "$pass_file"
  chmod 600 "$pass_file"

  cat > "$cnf_file" <<EOF
[req]
distinguished_name = req_distinguished_name
x509_extensions = v3_codesign
prompt = no

[req_distinguished_name]
CN = ${CERT_NAME}

[v3_codesign]
basicConstraints = critical, CA:FALSE
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
subjectKeyIdentifier = hash
EOF

  /usr/bin/openssl req -x509 -sha256 -newkey rsa:2048 -nodes -days 3650 \
    -config "$cnf_file" \
    -keyout "$key_file" \
    -out "$crt_file" >/dev/null 2>&1

  /usr/bin/openssl pkcs12 -export \
    -inkey "$key_file" \
    -in "$crt_file" \
    -out "$p12_file" \
    -passout "file:${pass_file}" \
    -certpbe PBE-SHA1-3DES \
    -keypbe PBE-SHA1-3DES \
    -macalg sha1

  log "Importing certificate into ${KEYCHAIN}..."
  security import "$p12_file" \
    -k "$KEYCHAIN" \
    -P "$p12_pass" \
    -T /usr/bin/codesign \
    -T /usr/bin/security >/dev/null

  log "Trusting certificate for code signing (macOS may prompt for your login password / Touch ID)..."
  security add-trusted-cert -r trustRoot -p codeSign -k "$KEYCHAIN" "$crt_file"

  sha="$(find_valid_identity || true)"
  if [[ -z "$sha" ]]; then
    fail "Failed to verify newly created code signing identity '${CERT_NAME}'."
  fi
  SIGN_IDENTITY="$sha"
  log "Created and trusted code signing certificate: ${CERT_NAME} (${SIGN_IDENTITY})"
}

log "Downloading ${DOWNLOAD_URL}..."
ZIP_FILE="${TMP_DIR}/MonitorControl.zip"
curl -fL --retry 3 --retry-delay 2 -o "$ZIP_FILE" "$DOWNLOAD_URL"

EXTRACT_DIR="${TMP_DIR}/extracted"
mkdir -p "$EXTRACT_DIR"
log "Extracting MonitorControl.app..."
ditto -x -k "$ZIP_FILE" "$EXTRACT_DIR"

APP_SRC="${EXTRACT_DIR}/MonitorControl.app"
HELPER_APP="${APP_SRC}/Contents/Library/LoginItems/MonitorControlHelper.app"

[[ -d "$APP_SRC" ]] || fail "MonitorControl.app not found in downloaded archive."
[[ -d "$HELPER_APP" ]] || fail "MonitorControlHelper.app not found inside MonitorControl.app."

log "Stripping extended attributes..."
xattr -cr "$APP_SRC"

SIGN_IDENTITY=""
ensure_codesign_identity

HELPER_ENTITLEMENTS="${TMP_DIR}/MonitorControlHelper.entitlements"
cat > "$HELPER_ENTITLEMENTS" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>com.apple.security.app-sandbox</key>
	<true/>
	<key>com.apple.security.cs.allow-jit</key>
	<true/>
	<key>com.apple.security.files.user-selected.read-only</key>
	<true/>
</dict>
</plist>
EOF

log "Signing MonitorControlHelper.app..."
codesign --force --sign "$SIGN_IDENTITY" \
  --options runtime \
  --timestamp=none \
  --entitlements "$HELPER_ENTITLEMENTS" \
  "$HELPER_APP"

log "Signing MonitorControl.app..."
codesign --force --sign "$SIGN_IDENTITY" \
  --options runtime \
  --timestamp=none \
  "$APP_SRC"

log "Verifying code signature..."
codesign --verify --deep --strict "$APP_SRC"

log "Stopping running MonitorControl (if any)..."
osascript -e 'tell application id "app.monitorcontrol.MonitorControl" to quit' >/dev/null 2>&1 || true
sleep 1
pkill -x MonitorControl >/dev/null 2>&1 || true
pkill -x MonitorControlHelper >/dev/null 2>&1 || true

log "Installing to ${APP_DST}..."
rm -rf "$APP_DST"
ditto "$APP_SRC" "$APP_DST"
xattr -cr "$APP_DST"

log "Launching ${APP_DST}..."
open "$APP_DST"

log "Done! MonitorControl has been installed and locally signed with '${CERT_NAME}'."
