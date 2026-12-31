#!/usr/bin/env bash
# shellcheck disable=SC1091
# EasyRelease Apple MAS Archive:归档 Mac App Store 构建、导出并签名 .pkg、本地校验。
# 不上传、不提交审核。需要 Apple Distribution 与 Mac Installer Distribution 证书。

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../../lib/common.sh
source "$SCRIPT_DIR/../../lib/common.sh"
# shellcheck source=../../apple/scripts/import-cert.sh
source "$SCRIPT_DIR/../../apple/scripts/import-cert.sh"

PROJECT_INPUT="${EASYRELEASE_PROJECT:-}"
SCHEME="${EASYRELEASE_SCHEME:-}"
TARGET="${EASYRELEASE_TARGET:-}"
CONFIGURATION="${EASYRELEASE_CONFIGURATION:-Release}"
TEAM_ID="${EASYRELEASE_TEAM_ID:-}"
ARCHIVE_INPUT="${EASYRELEASE_ARCHIVE_PATH:-}"
EXPORT_DIR_INPUT="${EASYRELEASE_EXPORT_DIR:-}"
EXPORT_METHOD="${EASYRELEASE_EXPORT_METHOD:-app-store-connect}"
VERSION_INPUT="${EASYRELEASE_VERSION:-}"
BUILD_INPUT="${EASYRELEASE_BUILD_NUMBER:-}"
ARCHS_INPUT="${EASYRELEASE_ARCHS-arm64 x86_64}"
BUNDLE_ID_INPUT="${EASYRELEASE_BUNDLE_ID:-}"
PROFILE_INPUT="${EASYRELEASE_MAS_PROFILE:-}"
PROFILES_MAP="${EASYRELEASE_PROVISIONING_PROFILES:-}"
ENTITLEMENTS_INPUT="${EASYRELEASE_ENTITLEMENTS:-}"
MIN_MACOS="${EASYRELEASE_MIN_MACOS:-}"
REQUIRED_FILES="${EASYRELEASE_REQUIRED_FILES:-}"
REQUIRED_ENTITLEMENTS="${EASYRELEASE_REQUIRED_ENTITLEMENTS:-com.apple.security.app-sandbox}"
REQUIRE_PROFILE="${EASYRELEASE_REQUIRE_PROFILE:-true}"
SKIP_EXPORT="${EASYRELEASE_SKIP_EXPORT:-false}"
EXPORT_ONLY="${EASYRELEASE_EXPORT_ONLY:-false}"
P12_BASE64="${EASYRELEASE_P12_BASE64:-}"
P12_PASSWORD="${EASYRELEASE_P12_PASSWORD:-}"
INSTALLER_P12_BASE64="${EASYRELEASE_INSTALLER_P12_BASE64:-}"
INSTALLER_P12_PASSWORD="${EASYRELEASE_INSTALLER_P12_PASSWORD:-}"
DEVELOPMENT_P12_BASE64="${EASYRELEASE_DEVELOPMENT_P12_BASE64:-}"
DEVELOPMENT_P12_PASSWORD="${EASYRELEASE_DEVELOPMENT_P12_PASSWORD:-}"
SIGNING_STYLE_INPUT="${EASYRELEASE_SIGNING_STYLE:-}"
KEYCHAIN_PASSWORD="${EASYRELEASE_KEYCHAIN_PASSWORD:-}"
ASC_KEY_ID="${EASYRELEASE_ASC_KEY_ID:-}"
ASC_ISSUER_ID="${EASYRELEASE_ASC_ISSUER_ID:-}"
ASC_KEY_P8="${EASYRELEASE_ASC_KEY_P8:-}"
DRY_RUN="${EASYRELEASE_DRY_RUN:-false}"
OUTPUT_DIR="${EASYRELEASE_OUTPUT_DIR:-}"
DEBUG="${EASYRELEASE_DEBUG:-false}"
WORKSPACE="${GITHUB_WORKSPACE:-$PWD}"
RUNNER_TEMP="${RUNNER_TEMP:-${TMPDIR:-/tmp}}"
export RUNNER_TEMP

KEY_DIR=""
ORIGINAL_DEFAULT_KEYCHAIN=""
cleanup() {
  if [ -n "$ORIGINAL_DEFAULT_KEYCHAIN" ]; then
    security default-keychain -d user -s "$ORIGINAL_DEFAULT_KEYCHAIN" >/dev/null 2>&1 || true
  fi
  easyrelease_cleanup_keychain
  if [ -n "$KEY_DIR" ]; then rm -rf "$KEY_DIR"; fi
  easyrelease_cleanup_temp
}
trap cleanup EXIT

[ "$(uname -s)" = "Darwin" ] || die "apple-mas-archive 只能在 macOS 上执行"
[ -n "$TEAM_ID" ] || die "team_id 不能为空"
if [ -z "$SCHEME" ] && [ -z "$TARGET" ]; then
  die "scheme 与 target 至少提供一个"
fi
if [ -n "$PROJECT_INPUT" ]; then
  PROJECT="$(abspath "$PROJECT_INPUT")"
  [ -d "$PROJECT" ] || die "Xcode 工程不存在:$PROJECT"
else
  PROJECT=""
  PROJECT_COUNT=0
  for candidate in "$WORKSPACE"/*.xcodeproj; do
    [ -d "$candidate" ] || continue
    PROJECT="$candidate"
    PROJECT_COUNT=$((PROJECT_COUNT + 1))
  done
  [ "$PROJECT_COUNT" -eq 1 ] || die "无法自动确定 Xcode 工程（找到 $PROJECT_COUNT 个）；请显式传 project"
fi

NAME_FOR_PATHS="${SCHEME:-$TARGET}"
if [ -z "$ARCHIVE_INPUT" ]; then
  ARCHIVE="$WORKSPACE/.build/MAS/$NAME_FOR_PATHS.xcarchive"
else
  ARCHIVE="$(abspath "$ARCHIVE_INPUT")"
fi
if [ -z "$EXPORT_DIR_INPUT" ]; then
  EXPORT_DIR="$WORKSPACE/.build/MAS/export"
else
  EXPORT_DIR="$(abspath "$EXPORT_DIR_INPUT")"
fi
EXPORT_OPTIONS_DIR="$WORKSPACE/.build/MAS"
EXPORT_OPTIONS="$EXPORT_OPTIONS_DIR/ExportOptions-$NAME_FOR_PATHS.plist"
OUT_DIR="${OUTPUT_DIR:-$WORKSPACE/easyrelease}"

PROFILE=""
PROFILE_UUID=""
PROFILE_APP_ID=""
if [ -n "$PROFILE_INPUT" ]; then
  PROFILE="$(abspath "$PROFILE_INPUT")"
  [ -f "$PROFILE" ] || die "profile 不存在:$PROFILE"
  if ! is_true "$DRY_RUN"; then
    PROFILE_PLIST="$(mktemp "${TMPDIR:-/tmp}/easyrelease-profile.XXXXXX")"
    easyrelease_temp "$PROFILE_PLIST"
    security cms -D -i "$PROFILE" >"$PROFILE_PLIST" 2>/dev/null || die "无法解析 profile:$PROFILE"
    PROFILE_UUID="$(plutil -extract UUID raw -o - "$PROFILE_PLIST" 2>/dev/null || true)"
    PROFILE_APP_ID="$(/usr/libexec/PlistBuddy -c 'Print :Entitlements:com.apple.application-identifier' "$PROFILE_PLIST" 2>/dev/null || true)"
    [ -n "$PROFILE_UUID" ] || die "profile 缺少 UUID"
    if [ -n "$BUNDLE_ID_INPUT" ] && [ -n "$PROFILE_APP_ID" ]; then
      case "$PROFILE_APP_ID" in
        *."$BUNDLE_ID_INPUT") ;;
        *) die "profile application-identifier=$PROFILE_APP_ID 与 bundle_id=$BUNDLE_ID_INPUT 不一致" ;;
      esac
    fi
  fi
fi
case "$SIGNING_STYLE_INPUT" in
  ""|auto|automatic) SIGNING_STYLE="automatic" ;;
  manual) SIGNING_STYLE="manual" ;;
  *) die "signing_style 只能是 automatic 或 manual，当前:$SIGNING_STYLE_INPUT" ;;
esac
if [ "$SIGNING_STYLE_INPUT" = "" ] && [ -n "$PROFILE" ]; then
  SIGNING_STYLE="manual"
fi
if [ "$SIGNING_STYLE" = "manual" ] && { [ -z "$PROFILE" ] && [ -z "$PROFILES_MAP" ]; }; then
  die "manual 签名需要提供 profile 或 provisioning_profiles"
fi

if [ -n "$ENTITLEMENTS_INPUT" ]; then
  ENTITLEMENTS_INPUT="$(abspath "$ENTITLEMENTS_INPUT")"
  [ -f "$ENTITLEMENTS_INPUT" ] || die "entitlements 不存在:$ENTITLEMENTS_INPUT"
  plutil -lint "$ENTITLEMENTS_INPUT" >/dev/null || die "entitlements 不是有效 plist:$ENTITLEMENTS_INPUT"
fi

if is_true "$DRY_RUN"; then
  STATUS="dry-run"
else
  STATUS="ok"
  require_cmd xcodebuild
  require_cmd security
  require_cmd codesign
  require_cmd pkgutil
  if [ -n "$P12_BASE64" ]; then
    [ -n "$P12_PASSWORD" ] || die "p12_base64 需要同时提供 p12_password"
    if ! is_true "$SKIP_EXPORT" && [ -n "$INSTALLER_P12_BASE64" ] && [ -z "$INSTALLER_P12_PASSWORD" ]; then
      die "installer_p12_base64 需要同时提供 installer_p12_password"
    fi
  fi
  if [ -n "$DEVELOPMENT_P12_BASE64" ] && [ -z "$DEVELOPMENT_P12_PASSWORD" ]; then
    die "development_p12_base64 需要同时提供 development_p12_password"
  fi
  if [ -z "$P12_BASE64" ]; then
    if security find-identity -v -p codesigning 2>/dev/null | grep -Eq 'Apple Distribution|3rd Party Mac Developer Application'; then
      :
    else
      security find-identity -v -p codesigning 2>/dev/null | sed 's/^/  /' >&2 || true
      die "当前 keychain 中没有 Apple Distribution 证书；请提供 p12_base64 或先在 Xcode 中创建/下载证书"
    fi
    if [ "$SIGNING_STYLE" = "manual" ]; then
      warn "未提供 p12_base64：使用当前 keychain 中已有的 Apple Distribution 身份"
    fi
  fi
  if is_true "$EXPORT_ONLY"; then
    [ -d "$ARCHIVE" ] || die "没有可复用的 Archive:$ARCHIVE"
  fi
fi

if is_true "$EXPORT_ONLY"; then
  echo "复用已有 Archive:$ARCHIVE"
fi

note "EasyRelease Apple MAS Archive"
printf '  project    : %s\n' "$PROJECT"
[ -n "$SCHEME" ] && printf '  scheme     : %s\n' "$SCHEME"
[ -n "$TARGET" ] && [ -z "$SCHEME" ] && printf '  target     : %s\n' "$TARGET"
printf '  config     : %s\n' "$CONFIGURATION"
printf '  team id    : %s\n' "$TEAM_ID"
printf '  archive    : %s\n' "$ARCHIVE"
printf '  export dir : %s\n' "$EXPORT_DIR"
printf '  signing    : %s\n' "$SIGNING_STYLE"
printf '  dry_run    : %s\n' "$(is_true "$DRY_RUN" && echo true || echo false)"
if is_true "$DEBUG"; then
  printf '  runner os  : %s\n' "$(uname -srm)"
  printf '  xcode      : %s\n' "$(xcodebuild -version 2>/dev/null | sed -n '1p' || true)"
fi
end_note

if ! is_true "$DRY_RUN"; then
  APP_IDENTITY=""
  if [ -n "$P12_BASE64" ]; then
    if [ -z "$KEYCHAIN_PASSWORD" ]; then
      KEYCHAIN_PASSWORD="$(openssl rand -hex 16)"
    fi
    note "导入签名证书"
    easyrelease_import_cert "$P12_BASE64" "$P12_PASSWORD" "$KEYCHAIN_PASSWORD"
    if [ -n "$INSTALLER_P12_BASE64" ]; then
      easyrelease_import_additional_cert "$INSTALLER_P12_BASE64" "$INSTALLER_P12_PASSWORD" "$KEYCHAIN_PASSWORD"
    fi
    if [ -n "$DEVELOPMENT_P12_BASE64" ]; then
      easyrelease_import_additional_cert "$DEVELOPMENT_P12_BASE64" "$DEVELOPMENT_P12_PASSWORD" "$KEYCHAIN_PASSWORD"
    fi
    security set-key-partition-list -S apple-tool:,apple:,codesign:,productsign: -s \
      -k "$KEYCHAIN_PASSWORD" "$EASYRELEASE_KEYCHAIN" >/dev/null 2>&1 || true
    ORIGINAL_DEFAULT_KEYCHAIN="$(security default-keychain -d user 2>/dev/null | tr -d '" ' || true)"
    security default-keychain -d user -s "$EASYRELEASE_KEYCHAIN"
    APP_IDENTITY="$(easyrelease_find_identity "$TEAM_ID" "Apple Distribution")"
    ok "app 签名身份:$APP_IDENTITY"
    end_note
  elif [ "$SIGNING_STYLE" = "manual" ]; then
    APP_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null \
      | sed -n 's/.*"\(Apple Distribution: .*\)"/\1/p' \
      | grep -F "($TEAM_ID)" | head -n 1 || true)"
    [ -n "$APP_IDENTITY" ] || die "当前 keychain 中没有团队 $TEAM_ID 的 Apple Distribution 证书"
    ok "app 签名身份:$APP_IDENTITY"
  fi

  AUTH_ARGS=()
  if [ -n "$ASC_KEY_ID" ] && [ -n "$ASC_ISSUER_ID" ] && [ -n "$ASC_KEY_P8" ]; then
    KEY_DIR="$(mktemp -d "$RUNNER_TEMP/easyrelease-mas-archive.XXXXXX")"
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
    [ -s "$KEY_FILE" ] || die "asc_key_p8 解析失败（需要 PEM 或 base64）"
    AUTH_ARGS=(
      -authenticationKeyPath "$KEY_FILE"
      -authenticationKeyID "$ASC_KEY_ID"
      -authenticationKeyIssuerID "$ASC_ISSUER_ID"
    )
  fi

  if [ -n "$PROFILE" ]; then
    PROFILE_DIRS=(
      "$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"
      "$HOME/Library/MobileDevice/Provisioning Profiles"
    )
    for dir in "${PROFILE_DIRS[@]}"; do
      mkdir -p "$dir"
      cp "$PROFILE" "$dir/$PROFILE_UUID.provisionprofile"
      chmod 600 "$dir/$PROFILE_UUID.provisionprofile"
    done
    ok "已安装商店描述文件:$PROFILE_UUID"
  fi

  XCODE_PROJECT_ARGS=(-project "$PROJECT")
  if [ -n "$SCHEME" ]; then
    XCODE_PROJECT_ARGS+=(-scheme "$SCHEME")
  else
    XCODE_PROJECT_ARGS+=(-target "$TARGET")
  fi

  COMMON_ARGS=(
    -configuration "$CONFIGURATION"
    -destination 'generic/platform=macOS'
    DEVELOPMENT_TEAM="$TEAM_ID"
  )
  if [ -n "$ARCHS_INPUT" ]; then
    COMMON_ARGS+=(ARCHS="$ARCHS_INPUT" ONLY_ACTIVE_ARCH=NO)
  fi
  [ -n "$VERSION_INPUT" ] && COMMON_ARGS+=(MARKETING_VERSION="$VERSION_INPUT")
  [ -n "$BUILD_INPUT" ] && COMMON_ARGS+=(CURRENT_PROJECT_VERSION="$BUILD_INPUT")
  if [ "$SIGNING_STYLE" = "manual" ]; then
    COMMON_ARGS+=(
      CODE_SIGN_STYLE=Manual
      CODE_SIGN_IDENTITY="$APP_IDENTITY"
      PROVISIONING_PROFILE_SPECIFIER="$PROFILE_UUID"
    )
  else
    COMMON_ARGS+=(CODE_SIGN_STYLE=Automatic)
  fi

  if is_true "$EXPORT_ONLY"; then
    ok "跳过归档（export_only）"
  else
    rm -rf "$ARCHIVE"
    mkdir -p "$(dirname "$ARCHIVE")"
    note "归档 Release"
    XCODE_ARGS=(xcodebuild "${XCODE_PROJECT_ARGS[@]}" "${COMMON_ARGS[@]}" -archivePath "$ARCHIVE")
    if [ "$SIGNING_STYLE" = "automatic" ]; then
      XCODE_ARGS+=(-allowProvisioningUpdates)
      if [ ${#AUTH_ARGS[@]} -gt 0 ]; then
        XCODE_ARGS+=("${AUTH_ARGS[@]}")
      fi
    fi
    XCODE_ARGS+=(archive)
    "${XCODE_ARGS[@]}"
    [ -d "$ARCHIVE" ] || die "归档未生成:$ARCHIVE"
    end_note
  fi

  VALIDATE_SCRIPT="$SCRIPT_DIR/../../apple-mas-validate/scripts/main.sh"
  ARCHIVE_VALIDATE_OUT="$OUT_DIR/mas-validate-archive"
  ARCHIVE_VALIDATE_OUTPUT="$RUNNER_TEMP/easyrelease-mas-archive-validate.txt"
  note "校验 Archive"
  rm -f "$ARCHIVE_VALIDATE_OUTPUT"
  env \
    GITHUB_OUTPUT="$ARCHIVE_VALIDATE_OUTPUT" \
    GITHUB_WORKSPACE="$WORKSPACE" \
    RUNNER_TEMP="$RUNNER_TEMP" \
    EASYRELEASE_VALIDATE_ARTIFACT="$ARCHIVE" \
    EASYRELEASE_BUNDLE_ID="$BUNDLE_ID_INPUT" \
    EASYRELEASE_VERSION="$VERSION_INPUT" \
    EASYRELEASE_BUILD_NUMBER="$BUILD_INPUT" \
    EASYRELEASE_TEAM_ID="$TEAM_ID" \
    EASYRELEASE_MIN_MACOS="$MIN_MACOS" \
    EASYRELEASE_ARCHS="$ARCHS_INPUT" \
    EASYRELEASE_REQUIRED_ENTITLEMENTS="$REQUIRED_ENTITLEMENTS" \
    EASYRELEASE_REQUIRED_FILES="$REQUIRED_FILES" \
    EASYRELEASE_REQUIRE_PROFILE=false \
    EASYRELEASE_OUTPUT_DIR="$ARCHIVE_VALIDATE_OUT" \
    EASYRELEASE_DEBUG="$DEBUG" \
    bash "$VALIDATE_SCRIPT"
  ARCHIVE_MANIFEST="$(sed -n 's/^manifest_path=//p' "$ARCHIVE_VALIDATE_OUTPUT" | tail -n 1)"
  end_note

  ARCHIVE_APP="$(find "$ARCHIVE/Products/Applications" -maxdepth 1 -type d -name '*.app' 2>/dev/null | head -n 1)"
  [ -n "$ARCHIVE_APP" ] || die "Archive 的 Products/Applications 中没有 .app"
  APP_INFO="$ARCHIVE_APP/Contents/Info.plist"
  ACTUAL_BUNDLE_ID="$(plutil -extract CFBundleIdentifier raw -o - "$APP_INFO" 2>/dev/null || true)"
  ACTUAL_VERSION="$(plutil -extract CFBundleShortVersionString raw -o - "$APP_INFO" 2>/dev/null || true)"
  ACTUAL_BUILD="$(plutil -extract CFBundleVersion raw -o - "$APP_INFO" 2>/dev/null || true)"
  [ -n "$ACTUAL_BUNDLE_ID" ] || die "无法读取 Archive 应用的 Bundle ID"
  [ -n "$ACTUAL_VERSION" ] || die "无法读取 Archive 应用的版本号"
  [ -n "$ACTUAL_BUILD" ] || die "无法读取 Archive 应用的构建号"

  if [ "$SIGNING_STYLE" = "manual" ] && [ -z "$PROFILES_MAP" ]; then
    [ -n "$PROFILE_UUID" ] || die "manual 导出需要 profile 或 provisioning_profiles"
    MAP_BUNDLE_ID="${BUNDLE_ID_INPUT:-$ACTUAL_BUNDLE_ID}"
    PROFILES_MAP="$MAP_BUNDLE_ID=$PROFILE_UUID"
  fi
  if [ -n "$PROFILES_MAP" ]; then
    while IFS= read -r line; do
      line="$(printf '%s' "$line" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')"
      [ -n "$line" ] || continue
      case "$line" in
        *=*)
          map_bundle="${line%%=*}"
          map_value="${line#*=}"
          [ -n "$map_bundle" ] && [ -n "$map_value" ] || die "provisioning_profiles 行不完整:$line"
          ;;
        *) die "provisioning_profiles 行格式应为 bundle_id=specifier:$line" ;;
      esac
    done <<< "$PROFILES_MAP"
    if ! printf '%s\n' "$PROFILES_MAP" | grep -q "^${ACTUAL_BUNDLE_ID}="; then
      die "provisioning_profiles 缺少主应用 $ACTUAL_BUNDLE_ID 的映射"
    fi
  fi

  mkdir -p "$EXPORT_OPTIONS_DIR"
  export EASYRELEASE_PLIST_METHOD="$EXPORT_METHOD"
  export EASYRELEASE_PLIST_TEAM_ID="$TEAM_ID"
  export EASYRELEASE_PLIST_SIGNING_STYLE="$SIGNING_STYLE"
  export EASYRELEASE_PLIST_PROFILES="$PROFILES_MAP"
  python3 - "$EXPORT_OPTIONS" <<'PY'
import os, plistlib, sys
options = {
    "method": os.environ["EASYRELEASE_PLIST_METHOD"],
    "signingStyle": os.environ["EASYRELEASE_PLIST_SIGNING_STYLE"],
    "teamID": os.environ["EASYRELEASE_PLIST_TEAM_ID"],
    "uploadSymbols": True,
    "stripSwiftSymbols": True,
    "manageAppVersionAndBuildNumber": False,
}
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
if profiles:
    options["provisioningProfiles"] = profiles
with open(sys.argv[1], "wb") as handle:
    plistlib.dump(options, handle)
PY
  plutil -lint "$EXPORT_OPTIONS" >/dev/null

  PKG=""
  PKG_MANIFEST=""
  SHA256=""
  if is_true "$SKIP_EXPORT"; then
    ok "已按 skip_export 跳过导出"
  else
    rm -rf "$EXPORT_DIR"
    mkdir -p "$EXPORT_DIR"
    note "导出 App Store 包（${EXPORT_METHOD} / ${SIGNING_STYLE}）"
    EXPORT_ARGS=(
      xcodebuild -exportArchive
      -archivePath "$ARCHIVE"
      -exportPath "$EXPORT_DIR"
      -exportOptionsPlist "$EXPORT_OPTIONS"
    )
    if [ "$SIGNING_STYLE" = "automatic" ]; then
      EXPORT_ARGS+=(-allowProvisioningUpdates)
      if [ ${#AUTH_ARGS[@]} -gt 0 ]; then
        EXPORT_ARGS+=("${AUTH_ARGS[@]}")
      fi
    fi
    "${EXPORT_ARGS[@]}"
    PKG_COUNT=0
    while IFS= read -r pkg; do
      [ -n "$pkg" ] || continue
      PKG_COUNT=$((PKG_COUNT + 1))
      PKG="$pkg"
    done < <(find "$EXPORT_DIR" -maxdepth 1 -type f -name '*.pkg' -print)
    [ "$PKG_COUNT" -eq 1 ] || die "导出目录应恰好有一个 .pkg，实际找到 $PKG_COUNT 个"
    end_note

    PKG_VALIDATE_OUT="$OUT_DIR/mas-validate-pkg"
    PKG_VALIDATE_OUTPUT="$RUNNER_TEMP/easyrelease-mas-pkg-validate.txt"
    note "校验导出 pkg"
    rm -f "$PKG_VALIDATE_OUTPUT"
    env \
      GITHUB_OUTPUT="$PKG_VALIDATE_OUTPUT" \
      GITHUB_WORKSPACE="$WORKSPACE" \
      RUNNER_TEMP="$RUNNER_TEMP" \
      EASYRELEASE_VALIDATE_ARTIFACT="$PKG" \
      EASYRELEASE_BUNDLE_ID="$ACTUAL_BUNDLE_ID" \
      EASYRELEASE_VERSION="$ACTUAL_VERSION" \
      EASYRELEASE_BUILD_NUMBER="$ACTUAL_BUILD" \
      EASYRELEASE_TEAM_ID="$TEAM_ID" \
      EASYRELEASE_MIN_MACOS="$MIN_MACOS" \
      EASYRELEASE_ARCHS="$ARCHS_INPUT" \
      EASYRELEASE_REQUIRED_ENTITLEMENTS="$REQUIRED_ENTITLEMENTS" \
      EASYRELEASE_REQUIRED_FILES="$REQUIRED_FILES" \
      EASYRELEASE_REQUIRE_PROFILE="$REQUIRE_PROFILE" \
      EASYRELEASE_OUTPUT_DIR="$PKG_VALIDATE_OUT" \
      EASYRELEASE_DEBUG="$DEBUG" \
      bash "$VALIDATE_SCRIPT"
    PKG_MANIFEST="$(sed -n 's/^manifest_path=//p' "$PKG_VALIDATE_OUTPUT" | tail -n 1)"
    end_note
    SHA256="$(sha256_file "$PKG")"
    printf '%s  %s\n' "$SHA256" "$(basename "$PKG")" > "$PKG.sha256"
  fi
else
  ACTUAL_BUNDLE_ID="$BUNDLE_ID_INPUT"
  ACTUAL_VERSION="$VERSION_INPUT"
  ACTUAL_BUILD="$BUILD_INPUT"
  ARCHIVE_MANIFEST=""
  PKG=""
  PKG_MANIFEST=""
  SHA256=""
  mkdir -p "$EXPORT_OPTIONS_DIR"
  export EASYRELEASE_PLIST_METHOD="$EXPORT_METHOD"
  export EASYRELEASE_PLIST_TEAM_ID="$TEAM_ID"
  export EASYRELEASE_PLIST_SIGNING_STYLE="$SIGNING_STYLE"
  export EASYRELEASE_PLIST_PROFILES="$PROFILES_MAP"
  python3 - "$EXPORT_OPTIONS" <<'PY'
import os, plistlib, sys
options = {
    "method": os.environ["EASYRELEASE_PLIST_METHOD"],
    "signingStyle": os.environ["EASYRELEASE_PLIST_SIGNING_STYLE"],
    "teamID": os.environ["EASYRELEASE_PLIST_TEAM_ID"],
    "uploadSymbols": True,
    "stripSwiftSymbols": True,
    "manageAppVersionAndBuildNumber": False,
}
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
if profiles:
    options["provisioningProfiles"] = profiles
with open(sys.argv[1], "wb") as handle:
    plistlib.dump(options, handle)
PY
  plutil -lint "$EXPORT_OPTIONS" >/dev/null
fi

mkdir -p "$OUT_DIR"
MANIFEST="$OUT_DIR/apple-mas-archive-manifest.json"
CREATED_AT="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
XCODE_VERSION="$(xcodebuild -version 2>/dev/null | sed -n '1p' || true)"
MACOS_VERSION="$(sw_vers -productVersion 2>/dev/null || echo unknown)"
cat > "$MANIFEST" <<JSON
{
  "schema": 1,
  "platform": "apple",
  "type": "mas-archive",
  "status": "$(json_escape "$STATUS")",
  "dry_run": $(json_bool "$DRY_RUN"),
  "project": "$(json_escape "$PROJECT")",
  "scheme": "$(json_escape "$SCHEME")",
  "target": "$(json_escape "$TARGET")",
  "configuration": "$(json_escape "$CONFIGURATION")",
  "team_id": "$(json_escape "$TEAM_ID")",
  "bundle_id": "$(json_escape "$ACTUAL_BUNDLE_ID")",
  "version": "$(json_escape "$ACTUAL_VERSION")",
  "build": "$(json_escape "$ACTUAL_BUILD")",
  "archive_path": "$(json_escape "$ARCHIVE")",
  "pkg_path": "$(json_escape "$PKG")",
  "sha256": "$(json_escape "$SHA256")",
  "export_dir": "$(json_escape "$EXPORT_DIR")",
  "export_options": "$(json_escape "$EXPORT_OPTIONS")",
  "export_method": "$(json_escape "$EXPORT_METHOD")",
  "signing_style": "$(json_escape "$SIGNING_STYLE")",
  "profile": "$(json_escape "$PROFILE")",
  "archive_manifest_path": "$(json_escape "$ARCHIVE_MANIFEST")",
  "pkg_manifest_path": "$(json_escape "$PKG_MANIFEST")",
  "toolchain": {
    "xcode": "$(json_escape "$XCODE_VERSION")",
    "macos": "$(json_escape "$MACOS_VERSION")"
  },
  "created_at": "$(json_escape "$CREATED_AT")"
}
JSON

write_output archive_path "$ARCHIVE"
write_output pkg_path "$PKG"
write_output sha256 "$SHA256"
write_output manifest_path "$MANIFEST"
write_output archive_manifest_path "$ARCHIVE_MANIFEST"
write_output pkg_manifest_path "$PKG_MANIFEST"
write_output bundle_id "$ACTUAL_BUNDLE_ID"
write_output version "$ACTUAL_VERSION"
write_output build_number "$ACTUAL_BUILD"
if is_true "$DRY_RUN"; then
  write_output verified false
else
  write_output verified true
fi

{
  echo "### EasyRelease Apple MAS Archive"
  echo ""
  echo "| 项 | 值 |"
  echo "|---|---|"
  echo "| Scheme | ${SCHEME:-$TARGET} |"
  echo "| Archive | \`$(basename "$ARCHIVE")\` |"
  echo "| PKG | \`${PKG:-—}\` |"
  echo "| SHA-256 | \`${SHA256:-—}\` |"
  echo "| Manifest | \`$MANIFEST\` |"
} | append_summary

ok "完成:$MANIFEST"
