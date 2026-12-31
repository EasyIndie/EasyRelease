#!/usr/bin/env bash
# shellcheck disable=SC1091
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/../../lib/common.sh"
source "$SCRIPT_DIR/../../apple/scripts/import-cert.sh"

APP="$(abspath "${EASYRELEASE_APP:-}")"
PROFILE="$(abspath "${EASYRELEASE_MAS_PROFILE:-}")"
ENTITLEMENTS="${EASYRELEASE_ENTITLEMENTS:-}"
IDENTITY="${EASYRELEASE_IDENTITY:-}"
INSTALLER_IDENTITY="${EASYRELEASE_INSTALLER_IDENTITY:-}"
TEAM_ID="${EASYRELEASE_TEAM_ID:-}"
P12_BASE64="${EASYRELEASE_P12_BASE64:-}"
P12_PASSWORD="${EASYRELEASE_P12_PASSWORD:-}"
INSTALLER_P12_BASE64="${EASYRELEASE_INSTALLER_P12_BASE64:-}"
INSTALLER_P12_PASSWORD="${EASYRELEASE_INSTALLER_P12_PASSWORD:-}"
KEYCHAIN_PASSWORD="${EASYRELEASE_KEYCHAIN_PASSWORD:-}"
PKG_ID="${EASYRELEASE_PKG_ID:-}"
VERSION="${EASYRELEASE_VERSION:-}"
INSTALL_LOCATION="${EASYRELEASE_INSTALL_LOCATION:-/Applications}"
OUTPUT_INPUT="${EASYRELEASE_OUTPUT:-}"
OUTPUT_DIR="${EASYRELEASE_OUTPUT_DIR:-}"
DRY_RUN="${EASYRELEASE_DRY_RUN:-false}"
WORKSPACE="${GITHUB_WORKSPACE:-$PWD}"
RUNNER_TEMP="${RUNNER_TEMP:-${TMPDIR:-/tmp}}"
export RUNNER_TEMP
TMP_DIR=""

cleanup() {
  if [ -n "$TMP_DIR" ]; then rm -rf "$TMP_DIR"; fi
  easyrelease_cleanup_keychain
  easyrelease_cleanup_temp
}
trap cleanup EXIT

[ -d "$APP" ] && [[ "$APP" == *.app ]] || die "app 必须是一个 .app 目录: $APP"
[ -f "$PROFILE" ] || die "MAC_APP_STORE profile 不存在: $PROFILE"
if [ -n "$ENTITLEMENTS" ]; then
  ENTITLEMENTS="$(abspath "$ENTITLEMENTS")"
  [ -f "$ENTITLEMENTS" ] || die "entitlements 不存在: $ENTITLEMENTS"
  plutil -lint "$ENTITLEMENTS" >/dev/null
fi
if ! is_true "$DRY_RUN"; then
  [ "$(uname -s)" = "Darwin" ] || die "apple-mas-pkg 只能在 macOS 上执行"
  require_cmd codesign
  require_cmd productbuild
  require_cmd productsign
  require_cmd pkgutil
  if [ -n "$P12_BASE64" ]; then
    [ -n "$P12_PASSWORD" ] || die "p12_base64 需要同时提供 p12_password"
    if [ -z "$KEYCHAIN_PASSWORD" ]; then
      KEYCHAIN_PASSWORD="$(openssl rand -hex 16)"
    fi
    easyrelease_import_cert "$P12_BASE64" "$P12_PASSWORD" "$KEYCHAIN_PASSWORD"
    if [ -n "$INSTALLER_P12_BASE64" ]; then
      [ -n "$INSTALLER_P12_PASSWORD" ] || die "installer_p12_base64 需要同时提供 installer_p12_password"
      easyrelease_import_additional_cert "$INSTALLER_P12_BASE64" "$INSTALLER_P12_PASSWORD" "$KEYCHAIN_PASSWORD"
    fi
    security set-key-partition-list -S apple-tool:,apple:,codesign:,productsign: -s \
      -k "$KEYCHAIN_PASSWORD" "$EASYRELEASE_KEYCHAIN" >/dev/null 2>&1 || true
    if [ -z "$IDENTITY" ]; then
      IDENTITY="$(easyrelease_find_identity "$TEAM_ID" "Apple Distribution")"
    fi
    if [ -z "$INSTALLER_IDENTITY" ]; then
      INSTALLER_IDENTITY="$(security find-identity -v "$EASYRELEASE_KEYCHAIN" \
        | sed -n 's/.*"\(Mac Installer Distribution: .*\)"/\1/p; s/.*"\(3rd Party Mac Developer Installer: .*\)"/\1/p' \
        | if [ -n "$TEAM_ID" ]; then grep -F "($TEAM_ID)" || true; else cat; fi \
        | head -n 1)"
    fi
  fi
  [ -n "$IDENTITY" ] || die "identity 不能为空"
  [ -n "$INSTALLER_IDENTITY" ] || die "installer_identity 不能为空"
fi
[[ "$INSTALL_LOCATION" == /* ]] || die "install_location 必须以 / 开头"
INFO="$APP/Contents/Info.plist"
[ -f "$INFO" ] || die "缺少 $INFO"
BUNDLE_ID="$(plutil -extract CFBundleIdentifier raw -o - "$INFO" 2>/dev/null || true)"
[ -n "$BUNDLE_ID" ] || die "Info.plist 缺少 CFBundleIdentifier"
[ -n "$VERSION" ] || VERSION="$(plutil -extract CFBundleShortVersionString raw -o - "$INFO" 2>/dev/null || true)"
[ -n "$VERSION" ] || die "无法确定版本号"
[ -n "$PKG_ID" ] || PKG_ID="$BUNDLE_ID.pkg"
if [ -z "$OUTPUT_INPUT" ]; then
  APP_NAME="$(basename "$APP" .app)"
  OUTPUT_INPUT="$WORKSPACE/dist/$APP_NAME-macos-$VERSION-appstore.pkg"
fi
OUT_PKG="$(abspath "$OUTPUT_INPUT")"
OUT_DIR="${OUTPUT_DIR:-$WORKSPACE/easyrelease}"
mkdir -p "$OUT_DIR" "$(dirname "$OUT_PKG")"

note "EasyRelease Apple MAS PKG"
printf '  app          : %s\n' "$APP"
printf '  profile      : %s\n' "$PROFILE"
printf '  bundle id    : %s\n' "$BUNDLE_ID"
printf '  version      : %s\n' "$VERSION"
printf '  pkg id       : %s\n' "$PKG_ID"
printf '  install at   : %s\n' "$INSTALL_LOCATION"
printf '  dry_run      : %s\n' "$(is_true "$DRY_RUN" && echo true || echo false)"
end_note

STARTED="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
if ! is_true "$DRY_RUN"; then
  PROFILE_APPID="$(security cms -D -i "$PROFILE" 2>/dev/null | python3 -c 'import plistlib,sys; print(plistlib.loads(sys.stdin.buffer.read()).get("Entitlements", {}).get("com.apple.application-identifier", ""))' 2>/dev/null || true)"
  case "$PROFILE_APPID" in
    *."$BUNDLE_ID") ;;
    *) die "profile application-identifier=$PROFILE_APPID 与 bundle id=$BUNDLE_ID 不一致" ;;
  esac
  cp "$PROFILE" "$APP/Contents/embedded.provisionprofile"
  chmod 0644 "$APP/Contents/embedded.provisionprofile"
  if [ -n "$ENTITLEMENTS" ]; then
    codesign --force --options runtime --timestamp --entitlements "$ENTITLEMENTS" --sign "$IDENTITY" "$APP" >/dev/null
  else
    codesign --force --options runtime --timestamp --sign "$IDENTITY" "$APP" >/dev/null
  fi
  chmod -R a+rX "$APP"
  codesign --verify --deep --strict --verbose=2 "$APP" >/dev/null
  TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/easyrelease-mas-pkg.XXXXXX")"
  UNSIGNED="$TMP_DIR/$(basename "$OUT_PKG" .pkg)-unsigned.pkg"
  productbuild --component "$APP" "$INSTALL_LOCATION" --identifier "$PKG_ID" --version "$VERSION" "$UNSIGNED"
  productsign --timestamp --sign "$INSTALLER_IDENTITY" "$UNSIGNED" "$OUT_PKG"
  pkgutil --check-signature "$OUT_PKG" >/dev/null
fi
SHA256=""
if [ -f "$OUT_PKG" ]; then SHA256="$(sha256_file "$OUT_PKG")"; printf '%s  %s\n' "$SHA256" "$(basename "$OUT_PKG")" > "$OUT_PKG.sha256"; fi
MANIFEST="$OUT_DIR/apple-mas-pkg-manifest.json"
cat > "$MANIFEST" <<JSON
{
  "schema": 1,
  "platform": "apple",
  "type": "apple-mas-pkg",
  "status": "$(is_true "$DRY_RUN" && echo dry-run || echo ok)",
  "dry_run": $(is_true "$DRY_RUN" && echo true || echo false),
  "app": "$(json_escape "$APP")",
  "bundle_id": "$(json_escape "$BUNDLE_ID")",
  "profile": "$(json_escape "$PROFILE")",
  "pkg_id": "$(json_escape "$PKG_ID")",
  "version": "$(json_escape "$VERSION")",
  "install_location": "$(json_escape "$INSTALL_LOCATION")",
  "pkg_path": "$(json_escape "$OUT_PKG")",
  "sha256": "$(json_escape "$SHA256")",
  "started_at": "$(json_escape "$STARTED")",
  "finished_at": "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
}
JSON
write_output pkg_path "$OUT_PKG"
write_output sha256 "$SHA256"
write_output manifest_path "$MANIFEST"
ok "Apple MAS PKG: $OUT_PKG"
