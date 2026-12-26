#!/usr/bin/env bash
# shellcheck disable=SC1091
# EasyRelease Apple PKG: 从 .app 构建未签名 .pkg。由 apple-pkg/action.yml 调用。

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../../lib/common.sh
source "$SCRIPT_DIR/../../lib/common.sh"

APP_INPUT="${EASYRELEASE_APP:-}"
DISTRIBUTION="${EASYRELEASE_DISTRIBUTION:-developer-id}"
INSTALL_LOCATION="${EASYRELEASE_INSTALL_LOCATION:-/Applications}"
SCRIPTS_DIR="${EASYRELEASE_SCRIPTS_DIR:-}"
RELOCATABLE="${EASYRELEASE_RELOCATABLE:-false}"
PKG_ID_INPUT="${EASYRELEASE_PKG_ID:-}"
VERSION="${EASYRELEASE_VERSION:-}"
OUTPUT_INPUT="${EASYRELEASE_OUTPUT:-}"
OUTPUT_DIR="${EASYRELEASE_OUTPUT_DIR:-}"
DEBUG="${EASYRELEASE_DEBUG:-false}"
WORKSPACE="${GITHUB_WORKSPACE:-$PWD}"
RUNNER_TEMP_DIR="${RUNNER_TEMP:-${TMPDIR:-/tmp}}"

cleanup_tmp() { [ -n "${WORK_TMP:-}" ] && rm -rf "$WORK_TMP"; }
trap cleanup_tmp EXIT
WORK_TMP="$(mktemp -d "$RUNNER_TEMP_DIR/easyrelease-pkg.XXXXXX")"

[ "$(uname -s)" = "Darwin" ] || die "apple-pkg 只能在 macOS 上执行"
[ -n "$APP_INPUT" ] || die "app 不能为空"
APP="$(abspath "$APP_INPUT")"
[ -d "$APP" ] && [[ "$APP" == *.app ]] || die "app 必须是一个 .app 目录:$APP"
INFO="$APP/Contents/Info.plist"
[ -f "$INFO" ] || die "缺少 $INFO"

case "$DISTRIBUTION" in
  developer-id|appstore) ;;
  *) die "distribution 只能是 developer-id 或 appstore,当前:$DISTRIBUTION" ;;
esac
[[ "$INSTALL_LOCATION" == /* ]] || die "install_location 必须以 / 开头:$INSTALL_LOCATION"
if [ "$DISTRIBUTION" = "appstore" ] && [ -n "$SCRIPTS_DIR" ]; then
  die "appstore 的 productbuild --component 不支持 scripts_dir"
fi
if [ -n "$SCRIPTS_DIR" ]; then
  SCRIPTS_DIR="$(abspath "$SCRIPTS_DIR")"
  [ -d "$SCRIPTS_DIR" ] || die "scripts_dir 不存在:$SCRIPTS_DIR"
fi

APP_NAME="$(basename "$APP" .app)"
BUNDLE_ID="$(plutil -extract CFBundleIdentifier raw -o - "$INFO" 2>/dev/null || true)"
[ -n "$BUNDLE_ID" ] || die "Info.plist 缺少 CFBundleIdentifier"
if [ -z "$VERSION" ]; then
  VERSION="$(plutil -extract CFBundleShortVersionString raw -o - "$INFO" 2>/dev/null || true)"
fi
[ -n "$VERSION" ] || die "无法确定版本号(Info.plist CFBundleShortVersionString 或 version 输入)"
PKG_ID="${PKG_ID_INPUT:-$BUNDLE_ID.pkg}"

note "EasyRelease Apple PKG"
printf '  app          : %s\n' "$APP"
printf '  distribution : %s\n' "$DISTRIBUTION"
printf '  bundle id    : %s\n' "$BUNDLE_ID"
printf '  version      : %s\n' "$VERSION"
printf '  pkg id       : %s\n' "$PKG_ID"
printf '  install at   : %s\n' "$INSTALL_LOCATION"
printf '  scripts dir  : %s\n' "${SCRIPTS_DIR:-—}"
if is_true "$DEBUG"; then
  printf '  runner os    : %s\n' "$(uname -srm)"
  printf '  xcode        : %s\n' "$(xcodebuild -version 2>/dev/null | sed -n '1p' || true)"
fi
end_note

STAGE="$WORK_TMP/root"
STAGE_APP_DIR="$STAGE/${INSTALL_LOCATION#/}"
mkdir -p "$STAGE_APP_DIR"
ditto "$APP" "$STAGE_APP_DIR/$APP_NAME.app"
chmod -R a+rX "$STAGE/$INSTALL_LOCATION" 2>/dev/null || chmod -R a+rX "$STAGE/${INSTALL_LOCATION#/}"
STAGED_APP="$STAGE_APP_DIR/$APP_NAME.app"

if [ -n "$OUTPUT_INPUT" ]; then
  OUT_PKG="$(abspath "$OUTPUT_INPUT")"
  mkdir -p "$(dirname "$OUT_PKG")"
elif [ "$DISTRIBUTION" = "appstore" ]; then
  OUT_PKG="$WORKSPACE/dist/$APP_NAME-$VERSION-appstore.pkg"
else
  OUT_PKG="$WORKSPACE/dist/$APP_NAME-$VERSION.pkg"
fi
mkdir -p "$(dirname "$OUT_PKG")"
UNSIGNED="$WORK_TMP/$APP_NAME-$VERSION-unsigned.pkg"

if [ "$DISTRIBUTION" = "appstore" ]; then
  require_cmd productbuild
  productbuild \
    --component "$STAGED_APP" "$INSTALL_LOCATION" \
    --identifier "$PKG_ID" \
    --version "$VERSION" \
    "$UNSIGNED"
else
  require_cmd pkgbuild
  COMPONENTS="$WORK_TMP/components.plist"
  PKGBUILD_ARGS=(
    --root "$STAGE"
    --identifier "$PKG_ID"
    --version "$VERSION"
    --install-location "/"
    --ownership recommended
  )
  pkgbuild --analyze --root "$STAGE" "$COMPONENTS" >/dev/null
  if /usr/libexec/PlistBuddy -c "Print :0:BundleIsRelocatable" "$COMPONENTS" >/dev/null 2>&1; then
    if is_true "$RELOCATABLE"; then
      /usr/libexec/PlistBuddy -c "Set :0:BundleIsRelocatable true" "$COMPONENTS"
    else
      /usr/libexec/PlistBuddy -c "Set :0:BundleIsRelocatable false" "$COMPONENTS"
    fi
  else
    if is_true "$RELOCATABLE"; then
      /usr/libexec/PlistBuddy -c "Add :0:BundleIsRelocatable bool true" "$COMPONENTS"
    else
      /usr/libexec/PlistBuddy -c "Add :0:BundleIsRelocatable bool false" "$COMPONENTS"
    fi
  fi
  PKGBUILD_ARGS+=(--component-plist "$COMPONENTS")
  if [ -n "$SCRIPTS_DIR" ]; then
    PKGBUILD_ARGS+=(--scripts "$SCRIPTS_DIR")
  fi
  pkgbuild "${PKGBUILD_ARGS[@]}" "$UNSIGNED"
fi

cp "$UNSIGNED" "$OUT_PKG"
SHA="$(sha256_of "$OUT_PKG")"
( cd "$(dirname "$OUT_PKG")" && printf '%s  %s\n' "$SHA" "$(basename "$OUT_PKG")" > "$(basename "$OUT_PKG").sha256" )

OUT_DIR="${OUTPUT_DIR:-$WORKSPACE/easyrelease}"
mkdir -p "$OUT_DIR"
MANIFEST="$OUT_DIR/apple-pkg-manifest.json"
CREATED_AT="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
XCODE_VERSION="$(xcodebuild -version 2>/dev/null | sed -n '1p' || true)"
MACOS_VERSION="$(sw_vers -productVersion 2>/dev/null || echo unknown)"
cat > "$MANIFEST" <<JSON
{
  "schema": 1,
  "platform": "apple",
  "type": "pkg-build",
  "status": "ok",
  "distribution": "$(json_escape "$DISTRIBUTION")",
  "app": "$(json_escape "$APP")",
  "pkg_path": "$(json_escape "$OUT_PKG")",
  "pkg_id": "$(json_escape "$PKG_ID")",
  "bundle_id": "$(json_escape "$BUNDLE_ID")",
  "version": "$(json_escape "$VERSION")",
  "install_location": "$(json_escape "$INSTALL_LOCATION")",
  "sha256": "$(json_escape "$SHA")",
  "toolchain": {
    "xcode": "$(json_escape "$XCODE_VERSION")",
    "macos": "$(json_escape "$MACOS_VERSION")"
  },
  "created_at": "$(json_escape "$CREATED_AT")"
}
JSON

write_output pkg_path "$OUT_PKG"
write_output sha256 "$SHA"
write_output manifest_path "$MANIFEST"
write_output pkg_id "$PKG_ID"
write_output version "$VERSION"
write_output bundle_id "$BUNDLE_ID"

{
  echo "### EasyRelease Apple PKG"
  echo ""
  echo "| 项 | 值 |"
  echo "|---|---|"
  echo "| 产物 | \`$(basename "$OUT_PKG")\` |"
  echo "| 分发 | $DISTRIBUTION |"
  echo "| Bundle ID | $BUNDLE_ID |"
  echo "| 版本 | $VERSION |"
  echo "| SHA-256 | \`$SHA\` |"
  echo "| Manifest | \`$MANIFEST\` |"
} | append_summary

ok "完成:$OUT_PKG"
