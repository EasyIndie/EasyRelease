#!/usr/bin/env bash
# shellcheck disable=SC1091
# EasyRelease Apple iOS Export: .xcarchive -> ExportOptions.plist -> IPA。
# 由 apple-ios-export/action.yml 调用;不做上传。

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../../lib/common.sh
source "$SCRIPT_DIR/../../lib/common.sh"

ARCHIVE_INPUT="${EASYRELEASE_ARCHIVE:-}"
EXPORT_DIR_INPUT="${EASYRELEASE_EXPORT_DIR:-}"
METHOD="${EASYRELEASE_METHOD:-app-store-connect}"
TEAM_ID="${EASYRELEASE_TEAM_ID:-}"
SIGNING_STYLE="${EASYRELEASE_SIGNING_STYLE:-automatic}"
PROFILES_INPUT="${EASYRELEASE_PROVISIONING_PROFILES:-}"
ASC_KEY_ID="${EASYRELEASE_ASC_KEY_ID:-}"
ASC_ISSUER_ID="${EASYRELEASE_ASC_ISSUER_ID:-}"
ASC_KEY_P8="${EASYRELEASE_ASC_KEY_P8:-}"
UPLOAD_SYMBOLS="${EASYRELEASE_UPLOAD_SYMBOLS:-true}"
MANAGE_VERSION="${EASYRELEASE_MANAGE_VERSION:-false}"
DRY_RUN="${EASYRELEASE_DRY_RUN:-false}"
OUTPUT_DIR="${EASYRELEASE_OUTPUT_DIR:-}"
DEBUG="${EASYRELEASE_DEBUG:-false}"
WORKSPACE="${GITHUB_WORKSPACE:-$PWD}"
RUNNER_TEMP_DIR="${RUNNER_TEMP:-${TMPDIR:-/tmp}}"

KEY_DIR=""
cleanup() {
  [ -n "$KEY_DIR" ] && rm -rf "$KEY_DIR"
  easyrelease_cleanup_temp
}
trap cleanup EXIT

[ "$(uname -s)" = "Darwin" ] || die "apple-ios-export 只能在 macOS 上执行"
[ -n "$ARCHIVE_INPUT" ] || die "archive 不能为空"
ARCHIVE="$(abspath "$ARCHIVE_INPUT")"
[ -d "$ARCHIVE" ] && [[ "$ARCHIVE" == *.xcarchive ]] || die "archive 必须是 .xcarchive 目录:$ARCHIVE"
[ -n "$TEAM_ID" ] || die "team_id 不能为空"
case "$SIGNING_STYLE" in
  automatic|manual) ;;
  *) die "signing_style 只能是 automatic 或 manual,当前:$SIGNING_STYLE" ;;
esac
if [ "$SIGNING_STYLE" = "manual" ] && [ -z "$PROFILES_INPUT" ]; then
  die "signing_style=manual 需要 provisioning_profiles(bundle_id=specifier,每行一个)"
fi

if [ -z "$EXPORT_DIR_INPUT" ]; then
  EXPORT_DIR="$WORKSPACE/dist/export"
else
  EXPORT_DIR="$(abspath "$EXPORT_DIR_INPUT")"
fi
mkdir -p "$EXPORT_DIR"
rm -rf "${EXPORT_DIR:?}"/*

note "EasyRelease Apple iOS Export"
printf '  archive      : %s\n' "$ARCHIVE"
printf '  export dir   : %s\n' "$EXPORT_DIR"
printf '  method       : %s\n' "$METHOD"
printf '  signing      : %s\n' "$SIGNING_STYLE"
printf '  team id      : %s\n' "$TEAM_ID"
printf '  dry_run      : %s\n' "$(is_true "$DRY_RUN" && echo true || echo false)"
if is_true "$DEBUG"; then
  printf '  runner os    : %s\n' "$(uname -srm)"
  printf '  xcode        : %s\n' "$(xcodebuild -version 2>/dev/null | sed -n '1p' || true)"
fi
end_note

EXPORT_OPTIONS="$EXPORT_DIR/ExportOptions.plist"
export EASYRELEASE_PLIST_METHOD="$METHOD"
export EASYRELEASE_PLIST_TEAM_ID="$TEAM_ID"
export EASYRELEASE_PLIST_SIGNING_STYLE="$SIGNING_STYLE"
export EASYRELEASE_PLIST_PROFILES="$PROFILES_INPUT"
if is_true "$UPLOAD_SYMBOLS"; then EASYRELEASE_PLIST_UPLOAD_SYMBOLS=true; else EASYRELEASE_PLIST_UPLOAD_SYMBOLS=false; fi
if is_true "$MANAGE_VERSION"; then EASYRELEASE_PLIST_MANAGE_VERSION=true; else EASYRELEASE_PLIST_MANAGE_VERSION=false; fi
export EASYRELEASE_PLIST_UPLOAD_SYMBOLS EASYRELEASE_PLIST_MANAGE_VERSION
python3 - "$EXPORT_OPTIONS" <<'PY'
import os, plistlib, sys
profiles = {}
for raw in os.environ.get("EASYRELEASE_PLIST_PROFILES", "").splitlines():
    line = raw.strip()
    if not line or line.startswith("#"):
        continue
    if "=" not in line:
        raise SystemExit(f"provisioning_profiles 行格式应为 bundle_id=specifier: {line}")
    key, value = line.split("=", 1)
    key, value = key.strip(), value.strip()
    if not key or not value:
        raise SystemExit(f"provisioning_profiles 行不完整: {line}")
    profiles[key] = value
options = {
    "method": os.environ["EASYRELEASE_PLIST_METHOD"],
    "destination": "export",
    "signingStyle": os.environ["EASYRELEASE_PLIST_SIGNING_STYLE"],
    "teamID": os.environ["EASYRELEASE_PLIST_TEAM_ID"],
    "uploadSymbols": os.environ["EASYRELEASE_PLIST_UPLOAD_SYMBOLS"] == "true",
    "manageAppVersionAndBuildNumber": os.environ["EASYRELEASE_PLIST_MANAGE_VERSION"] == "true",
}
if profiles:
    options["provisioningProfiles"] = profiles
with open(sys.argv[1], "wb") as handle:
    plistlib.dump(options, handle)
PY
plutil -lint "$EXPORT_OPTIONS" >/dev/null

IPA_PATH=""
STATUS="ok"
if is_true "$DRY_RUN"; then
  STATUS="dry-run"
else
  AUTH_ARGS=()
  if [ "$SIGNING_STYLE" = "automatic" ]; then
    if [ -n "$ASC_KEY_ID" ] && [ -n "$ASC_ISSUER_ID" ] && [ -n "$ASC_KEY_P8" ]; then
      KEY_DIR="$(mktemp -d "$RUNNER_TEMP_DIR/easyrelease-ios-export.XXXXXX")"
      easyrelease_temp "$KEY_DIR"
      KEY_FILE="$KEY_DIR/AuthKey_${ASC_KEY_ID}.p8"
      case "$ASC_KEY_P8" in
        *"BEGIN PRIVATE KEY"*)
          (umask 077; printf '%s\n' "$ASC_KEY_P8" > "$KEY_FILE")
          ;;
        *)
          (umask 077; printf '%s' "$ASC_KEY_P8" | openssl base64 -d -A > "$KEY_FILE")
          ;;
      esac
      chmod 600 "$KEY_FILE"
      AUTH_ARGS=(
        -authenticationKeyPath "$KEY_FILE"
        -authenticationKeyID "$ASC_KEY_ID"
        -authenticationKeyIssuerID "$ASC_ISSUER_ID"
      )
    fi
  fi
  XCODE_ARGS=(
    -exportArchive
    -archivePath "$ARCHIVE"
    -exportPath "$EXPORT_DIR"
    -exportOptionsPlist "$EXPORT_OPTIONS"
  )
  if [ "$SIGNING_STYLE" = "automatic" ]; then
    XCODE_ARGS+=(-allowProvisioningUpdates)
  fi
  # Xcode 27 导出使用系统 rsync;避免 Homebrew rsync 提前进入 PATH 导致 Copy failed。
  PATH="/usr/bin:/bin:/usr/sbin:/sbin" xcodebuild "${XCODE_ARGS[@]}" ${AUTH_ARGS[@]+"${AUTH_ARGS[@]}"}
  IPA_COUNT=0
  IPA_PATH=""
  while IFS= read -r ipa; do
    [ -n "$ipa" ] || continue
    IPA_COUNT=$((IPA_COUNT + 1))
    IPA_PATH="$ipa"
  done < <(find "$EXPORT_DIR" -maxdepth 1 -type f -name '*.ipa' -print)
  [ "$IPA_COUNT" -eq 1 ] || die "导出目录应恰好有一个 .ipa,实际找到 $IPA_COUNT 个"
fi

BUNDLE_ID="$(plutil -extract ApplicationProperties.CFBundleIdentifier raw -o - "$ARCHIVE/Info.plist" 2>/dev/null || true)"
VERSION="$(plutil -extract ApplicationProperties.CFBundleShortVersionString raw -o - "$ARCHIVE/Info.plist" 2>/dev/null || true)"
BUILD="$(plutil -extract ApplicationProperties.CFBundleVersion raw -o - "$ARCHIVE/Info.plist" 2>/dev/null || true)"

OUT_DIR="${OUTPUT_DIR:-$WORKSPACE/easyrelease}"
mkdir -p "$OUT_DIR"
MANIFEST="$OUT_DIR/apple-ios-export-manifest.json"
CREATED_AT="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
XCODE_VERSION="$(xcodebuild -version 2>/dev/null | sed -n '1p' || true)"
SHA=""
if [ -n "$IPA_PATH" ]; then SHA="$(sha256_of "$IPA_PATH")"; fi
cat > "$MANIFEST" <<JSON
{
  "schema": 1,
  "platform": "apple",
  "type": "ios-export",
  "status": "$(json_escape "$STATUS")",
  "archive": "$(json_escape "$ARCHIVE")",
  "ipa_path": "$(json_escape "$IPA_PATH")",
  "export_options": "$(json_escape "$EXPORT_OPTIONS")",
  "method": "$(json_escape "$METHOD")",
  "signing_style": "$(json_escape "$SIGNING_STYLE")",
  "team_id": "$(json_escape "$TEAM_ID")",
  "bundle_id": "$(json_escape "$BUNDLE_ID")",
  "version": "$(json_escape "$VERSION")",
  "build": "$(json_escape "$BUILD")",
  "dry_run": $(json_bool "$DRY_RUN"),
  "sha256": "$(json_escape "$SHA")",
  "toolchain": {
    "xcode": "$(json_escape "$XCODE_VERSION")"
  },
  "created_at": "$(json_escape "$CREATED_AT")"
}
JSON

write_output ipa_path "$IPA_PATH"
write_output export_options "$EXPORT_OPTIONS"
write_output manifest_path "$MANIFEST"

{
  echo "### EasyRelease Apple iOS Export"
  echo ""
  echo "| 项 | 值 |"
  echo "|---|---|"
  echo "| Archive | \`$(basename "$ARCHIVE")\` |"
  echo "| IPA | \`${IPA_PATH:-—}\` |"
  echo "| Signing | $SIGNING_STYLE |"
  echo "| Manifest | \`$MANIFEST\` |"
} | append_summary

ok "完成:${IPA_PATH:-$MANIFEST}"
