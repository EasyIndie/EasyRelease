#!/usr/bin/env bash
# shellcheck disable=SC1091
# EasyRelease Apple MAS Validate:本地校验 .app / .xcarchive / .pkg。
# 只读取产物；不联网、不上传、不修改签名，也不访问 App Store Connect。

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../../lib/common.sh
source "$SCRIPT_DIR/../../lib/common.sh"

TARGET_INPUT="${EASYRELEASE_VALIDATE_ARTIFACT:-}"
EXPECTED_BUNDLE_ID="${EASYRELEASE_BUNDLE_ID:-}"
EXPECTED_VERSION="${EASYRELEASE_VERSION:-}"
EXPECTED_BUILD="${EASYRELEASE_BUILD_NUMBER:-}"
EXPECTED_TEAM_ID="${EASYRELEASE_TEAM_ID:-}"
EXPECTED_MIN_MACOS="${EASYRELEASE_MIN_MACOS:-}"
EXPECTED_ARCHS="${EASYRELEASE_ARCHS:-arm64 x86_64}"
REQUIRED_ENTITLEMENTS="${EASYRELEASE_REQUIRED_ENTITLEMENTS:-com.apple.security.app-sandbox}"
REQUIRED_FILES="${EASYRELEASE_REQUIRED_FILES:-}"
REQUIRE_PROFILE="${EASYRELEASE_REQUIRE_PROFILE:-false}"
OUTPUT_DIR="${EASYRELEASE_OUTPUT_DIR:-}"
DEBUG="${EASYRELEASE_DEBUG:-false}"
WORKSPACE="${GITHUB_WORKSPACE:-$PWD}"

[ -n "$TARGET_INPUT" ] || die "artifact 不能为空"
TARGET="$(abspath "$TARGET_INPUT")"
[ -e "$TARGET" ] || die "路径不存在:$TARGET"

TEMP_DIRS=()
cleanup() {
  local dir
  if [ ${#TEMP_DIRS[@]} -gt 0 ]; then
    for dir in "${TEMP_DIRS[@]}"; do
      [ -n "$dir" ] && rm -rf "$dir"
    done
  fi
}
trap cleanup EXIT

make_temp_dir() {
  local dir
  dir="$(mktemp -d "${TMPDIR:-/tmp}/easyrelease-mas-validate.XXXXXX")"
  TEMP_DIRS+=("$dir")
  printf '%s' "$dir"
}

plist_raw() {
  plutil -extract "$2" raw -o - "$1" 2>/dev/null || true
}

entitlement_raw() {
  # entitlement 名称通常含点号；PlistBuddy 的 ":" 分隔语法不把点号当 keypath。
  /usr/libexec/PlistBuddy -c "Print :$2" "$1" 2>/dev/null || true
}

profile_value() {
  # profile 里的 team/app-id/expiry 字段用 ":" 分隔，避免点号被 plutil 当成 keypath。
  /usr/libexec/PlistBuddy -c "Print :$2" "$1" 2>/dev/null || true
}

norm_list() {
  # 逗号或换行分隔 -> 每行一个，去除首尾空白与空项。
  printf '%s\n' "${1:-}" | tr ',' '\n' | while IFS= read -r line; do
    line="$(printf '%s' "$line" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')"
    [ -n "$line" ] && printf '%s\n' "$line"
  done
}

json_array_from_lines() {
  local first=1 line out=""
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    if [ "$first" -eq 1 ]; then first=0; else out="$out, "; fi
    out="$out\"$(json_escape "$line")\""
  done
  printf '[%s]' "$out"
}

APP=""
ARCHIVE=""
PKG=""
STAGE="store"
KIND=""
case "$TARGET" in
  *.pkg) PKG="$TARGET"; KIND="pkg" ;;
  *.xcarchive) ARCHIVE="$TARGET"; KIND="xcarchive"; STAGE="archive" ;;
  *.app) APP="$TARGET"; KIND="app" ;;
  *) die "无法识别的产物类型:${TARGET}（支持 .app / .xcarchive / .pkg）" ;;
esac

note "EasyRelease Apple MAS Validate"
printf '  artifact   : %s\n' "$TARGET"
printf '  kind       : %s\n' "$KIND"
if is_true "$DEBUG"; then
  printf '  runner os  : %s\n' "$(uname -srm)"
fi
end_note

[ "$(uname -s)" = "Darwin" ] || die "apple-mas-validate 只能在 macOS 上执行"
require_cmd plutil
require_cmd codesign
require_cmd lipo
require_cmd pkgutil

# ---------------------------------------------------------------- 安装包签名 ----
if [ -n "$PKG" ]; then
  note "安装包签名"
  PKG_SIGNATURE="$(pkgutil --check-signature "$PKG" 2>&1 || true)"
  printf '%s\n' "$PKG_SIGNATURE" | sed 's/^/  /'
  if printf '%s' "$PKG_SIGNATURE" | grep -Ei 'no signature|not signed|unsigned' >/dev/null; then
    die "安装包未签名；App Store Connect 不接受未签名的 pkg"
  fi
  if printf '%s' "$PKG_SIGNATURE" | grep -q 'Developer ID'; then
    die "安装包使用 Developer ID 签名，这是站外分发产物，不是 App Store 构建"
  fi
  ok "pkg 已签名，且不是 Developer ID 分发签名"

  EXTRACT="$(make_temp_dir)/expanded"
  pkgutil --expand-full "$PKG" "$EXTRACT" >/dev/null
  APP="$(find "$EXTRACT" -type d -name '*.app' -maxdepth 5 | head -n 1)"
  [ -n "$APP" ] || die "pkg 中没有找到 .app 载荷"
  end_note
fi

# ---------------------------------------------------------------- Archive ----
if [ -n "$ARCHIVE" ]; then
  note "Archive 元数据"
  ARCHIVE_PLIST="$ARCHIVE/Info.plist"
  [ -f "$ARCHIVE_PLIST" ] || die "Archive 缺少 Info.plist:$ARCHIVE_PLIST"
  ARCHIVE_NAME="$(plist_raw "$ARCHIVE_PLIST" Name)"
  ARCHIVE_VERSION="$(plist_raw "$ARCHIVE_PLIST" ApplicationProperties.CFBundleShortVersionString)"
  ARCHIVE_BUILD="$(plist_raw "$ARCHIVE_PLIST" ApplicationProperties.CFBundleVersion)"
  ARCHIVE_IDENTITY="$(plist_raw "$ARCHIVE_PLIST" ApplicationProperties.SigningIdentity)"
  [ -n "$ARCHIVE_VERSION" ] && [ -n "$ARCHIVE_BUILD" ] || die "Archive 缺少版本或构建号"
  ok "Archive ${ARCHIVE_NAME:-unknown}:$ARCHIVE_VERSION ($ARCHIVE_BUILD)"
  if [ -n "$ARCHIVE_IDENTITY" ]; then
    printf '  签名身份：%s\n' "$ARCHIVE_IDENTITY"
    case "$ARCHIVE_IDENTITY" in
      *"Developer ID"*) die "Archive 使用 Developer ID 签名，不是 App Store 分发签名" ;;
    esac
  else
    warn "Archive 未记录签名身份；请用 Organizer 复核"
  fi
  APP="$(find "$ARCHIVE/Products/Applications" -maxdepth 1 -type d -name '*.app' 2>/dev/null | head -n 1)"
  [ -n "$APP" ] || die "Archive 的 Products/Applications 中没有 .app"
  end_note
fi

[ -n "$APP" ] || die "没有找到可校验的 .app"
[ -d "$APP/Contents" ] || die "不是有效的 macOS 应用包:$APP"

INFO="$APP/Contents/Info.plist"
[ -f "$INFO" ] || die "应用缺少 Info.plist:$INFO"

BUNDLE_ID="$(plist_raw "$INFO" CFBundleIdentifier)"
VERSION="$(plist_raw "$INFO" CFBundleShortVersionString)"
BUILD="$(plist_raw "$INFO" CFBundleVersion)"
MIN_OS="$(plist_raw "$INFO" LSMinimumSystemVersion)"
EXECUTABLE="$(plist_raw "$INFO" CFBundleExecutable)"
[ -n "$EXECUTABLE" ] || die "Info.plist 缺少 CFBundleExecutable"

note "标识与版本"
printf '  app        : %s\n' "$APP"
printf '  bundle     : %s %s (%s)\n' "$BUNDLE_ID" "$VERSION" "$BUILD"
[ -n "$BUNDLE_ID" ] || die "Info.plist 缺少 Bundle ID"
if [ -n "$EXPECTED_BUNDLE_ID" ]; then
  [ "$BUNDLE_ID" = "$EXPECTED_BUNDLE_ID" ] || die "Bundle ID 为 ${BUNDLE_ID}，期望 ${EXPECTED_BUNDLE_ID}"
fi
ok "Bundle ID:$BUNDLE_ID"
[ -n "$VERSION" ] || die "Info.plist 缺少 CFBundleShortVersionString"
[ -n "$BUILD" ] || die "Info.plist 缺少 CFBundleVersion"
[[ "$BUILD" =~ ^[0-9]+$ ]] || die "构建号不是纯数字:$BUILD"
if [ -n "$EXPECTED_VERSION" ]; then
  [ "$VERSION" = "$EXPECTED_VERSION" ] || die "版本为 ${VERSION}，期望 ${EXPECTED_VERSION}"
fi
if [ -n "$EXPECTED_BUILD" ]; then
  [ "$BUILD" = "$EXPECTED_BUILD" ] || die "构建号为 ${BUILD}，期望 ${EXPECTED_BUILD}"
fi
ok "版本：$VERSION ($BUILD)"
if [ -n "$EXPECTED_MIN_MACOS" ]; then
  [ "$MIN_OS" = "$EXPECTED_MIN_MACOS" ] || die "最低系统版本为 ${MIN_OS:-<缺失>}，期望 ${EXPECTED_MIN_MACOS}"
fi
[ -n "$MIN_OS" ] && ok "最低系统版本：$MIN_OS"
end_note

# ---------------------------------------------------------------- 架构 ----
if [ -n "$EXPECTED_ARCHS" ]; then
  note "架构"
  BINARY="$APP/Contents/MacOS/$EXECUTABLE"
  [ -f "$BINARY" ] || die "找不到可执行文件:$BINARY"
  ACTUAL_ARCHS="$(lipo -archs "$BINARY")"
  printf '  lipo：%s\n' "$ACTUAL_ARCHS"
  for arch in $EXPECTED_ARCHS; do
    found=0
    for actual in $ACTUAL_ARCHS; do
      [ "$actual" = "$arch" ] && found=1
    done
    [ "$found" -eq 1 ] || die "缺少 $arch 架构（实际:${ACTUAL_ARCHS}）"
  done
  ok "包含期望架构:$EXPECTED_ARCHS"
  end_note
fi

# ---------------------------------------------------------------- 必需文件 ----
REQUIRED_FILE_LINES="$(norm_list "$REQUIRED_FILES")"
if [ -n "$REQUIRED_FILE_LINES" ]; then
  note "必需文件"
  while IFS= read -r rel; do
    [ -n "$rel" ] || continue
    path="$APP/$rel"
    [ -e "$path" ] || die "缺少必需文件:$rel"
    case "$rel" in
      *.plist|*.xcprivacy)
        plutil -lint "$path" >/dev/null || die "不是有效 plist:$rel"
        ;;
    esac
    ok "$rel 存在"
  done <<< "$REQUIRED_FILE_LINES"
  end_note
fi

# ---------------------------------------------------------------- 代码签名 ----
note "代码签名"
SIGN_INFO="$(codesign -dvvv "$APP" 2>&1 || true)"
if ! codesign --verify --deep --strict "$APP" >/dev/null 2>&1; then
  printf '%s\n' "$SIGN_INFO" | sed 's/^/  /' >&2
  die "codesign --verify --deep --strict 未通过"
fi
ok "codesign 校验通过"

SIGNING_AUTHORITY="$(printf '%s\n' "$SIGN_INFO" | sed -n 's/^Authority=//p' | head -n 1)"
if printf '%s' "$SIGN_INFO" | grep -q 'Authority=Developer ID Application'; then
  die "使用 Developer ID Application 签名；这是站外分发产物，不是 App Store 构建"
fi
IS_TESTFLIGHT=0
if printf '%s' "$SIGN_INFO" | grep -q 'Authority=TestFlight Beta Distribution'; then
  IS_TESTFLIGHT=1
fi
if printf '%s' "$SIGN_INFO" | grep -qE 'Authority=(Apple Distribution|3rd Party Mac Developer Application|TestFlight Beta Distribution)'; then
  ok "签名身份为 App Store / TestFlight 分发证书"
elif [ "$STAGE" = "archive" ] && printf '%s' "$SIGN_INFO" | grep -q 'Authority=Apple Development'; then
  ok "Archive 使用 Apple Development 签名（自动签名的正常行为）；导出 pkg 时必须重签为分发证书"
else
  printf '%s\n' "$SIGN_INFO" | sed 's/^/  /' >&2
  die "未找到 Apple Distribution / 3rd Party Mac Developer Application 签名"
fi
TEAM_ID="$(printf '%s\n' "$SIGN_INFO" | sed -n 's/^TeamIdentifier=//p' | head -n 1)"
if [ -n "$TEAM_ID" ] && [ "$TEAM_ID" != "not set" ]; then
  if [ -n "$EXPECTED_TEAM_ID" ] && [ "$TEAM_ID" != "$EXPECTED_TEAM_ID" ]; then
    die "签名团队 ${TEAM_ID} 与期望 ${EXPECTED_TEAM_ID} 不一致"
  fi
  ok "TeamIdentifier:$TEAM_ID"
else
  TEAM_ID=""
  if [ -n "$EXPECTED_TEAM_ID" ]; then
    die "codesign 输出没有 TeamIdentifier，无法核对期望团队 $EXPECTED_TEAM_ID"
  fi
  warn "codesign 输出没有 TeamIdentifier"
fi

ENTITLEMENTS="$(make_temp_dir)/entitlements.plist"
if ! codesign -d --entitlements :- "$APP" >"$ENTITLEMENTS" 2>/dev/null; then
  die "无法读取应用 entitlements"
fi
if ! plutil -lint "$ENTITLEMENTS" >/dev/null 2>&1; then
  die "entitlements 不是有效 plist"
fi
GET_TASK_ALLOW="$(entitlement_raw "$ENTITLEMENTS" com.apple.security.get-task-allow)"

ENTITLEMENT_LINES="$(norm_list "$REQUIRED_ENTITLEMENTS")"
if [ -n "$ENTITLEMENT_LINES" ]; then
  while IFS= read -r key; do
    [ -n "$key" ] || continue
    value="$(entitlement_raw "$ENTITLEMENTS" "$key")"
    [ "$value" = "true" ] || die "缺少必需 entitlement:$key"
    ok "entitlement 已启用:$key"
  done <<< "$ENTITLEMENT_LINES"
fi
if [ "$GET_TASK_ALLOW" = "true" ]; then
  if [ "$STAGE" = "archive" ]; then
    warn "Archive 包含 get-task-allow（Apple Development 开发描述文件）；导出后必须消失，商店构建不允许"
  else
    die "构建包含 get-task-allow；这是调试构建，不能提交商店"
  fi
else
  ok "不含 get-task-allow"
fi
end_note

# ---------------------------------------------------------------- 描述文件 ----
PROFILE="$APP/Contents/embedded.provisionprofile"
PROFILE_NAME=""
PROFILE_APP_ID=""
PROFILE_EXPIRY=""
PROFILE_TEAM=""
PROFILE_STATUS="missing"
if [ -f "$PROFILE" ]; then
  note "描述文件"
  PROFILE_PLIST="$(make_temp_dir)/profile.plist"
  security cms -D -i "$PROFILE" >"$PROFILE_PLIST" 2>/dev/null || die "无法解析 embedded.provisionprofile"
  PROFILE_NAME="$(plist_raw "$PROFILE_PLIST" Name)"
  PROFILE_TEAM="$(plist_raw "$PROFILE_PLIST" TeamIdentifier.0)"
  PROFILE_APP_ID="$(profile_value "$PROFILE_PLIST" Entitlements:com.apple.application-identifier)"
  PROFILE_EXPIRY="$(plist_raw "$PROFILE_PLIST" ExpirationDate)"
  PROFILE_GET_TASK_ALLOW="$(profile_value "$PROFILE_PLIST" Entitlements:get-task-allow)"
  PROFILE_STATUS="present"
  [ -n "$PROFILE_NAME" ] && printf '  名称：%s\n' "$PROFILE_NAME"
  [ -n "$PROFILE_APP_ID" ] && printf '  application-identifier：%s\n' "$PROFILE_APP_ID"
  [ -n "$PROFILE_EXPIRY" ] && printf '  到期：%s\n' "$PROFILE_EXPIRY"
  if [ -n "$PROFILE_TEAM" ] && [ -n "$TEAM_ID" ] && [ "$PROFILE_TEAM" != "$TEAM_ID" ]; then
    die "描述文件团队 $PROFILE_TEAM 与签名团队 $TEAM_ID 不一致"
  fi
  if [ -n "$PROFILE_APP_ID" ]; then
    case "$PROFILE_APP_ID" in
      *."$BUNDLE_ID") ;;
      *) die "描述文件 application-identifier 与 $BUNDLE_ID 不匹配" ;;
    esac
  fi
  if [ "$PROFILE_GET_TASK_ALLOW" = "true" ]; then
    if [ "$STAGE" = "archive" ]; then
      warn "Archive 使用开发描述文件（get-task-allow=true）；导出后会换成商店分发描述文件"
    else
      die "描述文件允许 get-task-allow；不能提交商店"
    fi
  fi
  if [ -n "$PROFILE_EXPIRY" ]; then
    EXPIRY_EPOCH="$(date -j -u -f '%Y-%m-%dT%H:%M:%SZ' "$PROFILE_EXPIRY" +%s 2>/dev/null || echo 0)"
    NOW_EPOCH="$(date -u +%s)"
    if [ "$EXPIRY_EPOCH" -le "$NOW_EPOCH" ]; then
      die "描述文件已过期（${PROFILE_EXPIRY}）"
    fi
    ok "描述文件未过期"
  else
    warn "描述文件缺少 ExpirationDate"
  fi
  end_note
elif [ "$IS_TESTFLIGHT" = "1" ]; then
  PROFILE_STATUS="testflight-resigned"
  ok "TestFlight 安装的构建由系统重签，不嵌入描述文件（预期）"
elif [ "$STAGE" = "archive" ]; then
  PROFILE_STATUS="absent-archive"
  printf '  提示：Archive 未嵌入描述文件；导出 pkg 时会使用商店分发描述文件\n'
elif is_true "$REQUIRE_PROFILE"; then
  die "应用包没有 embedded.provisionprofile；App Store 分发必须包含商店描述文件"
else
  warn "应用包没有 embedded.provisionprofile；App Store 分发通常应包含它，请用 Organizer 复核"
fi

# ---------------------------------------------------------------- manifest ----
OUT_DIR="${OUTPUT_DIR:-$WORKSPACE/easyrelease}"
mkdir -p "$OUT_DIR"
MANIFEST="$OUT_DIR/apple-mas-validate-manifest.json"
CREATED_AT="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
REQUIRED_ENTITLEMENTS_JSON="$(norm_list "$REQUIRED_ENTITLEMENTS" | json_array_from_lines)"
REQUIRED_FILES_JSON="$(norm_list "$REQUIRED_FILES" | json_array_from_lines)"
ARCHS_JSON="$(printf '%s\n' "$EXPECTED_ARCHS" | tr ' ' '\n' | sed '/^$/d' | json_array_from_lines)"

cat > "$MANIFEST" <<JSON
{
  "schema": 1,
  "platform": "apple",
  "type": "mas-validate",
  "status": "ok",
  "verified": true,
  "artifact": "$(json_escape "$TARGET")",
  "artifact_kind": "$(json_escape "$KIND")",
  "stage": "$(json_escape "$STAGE")",
  "app": "$(json_escape "$APP")",
  "bundle_id": "$(json_escape "$BUNDLE_ID")",
  "version": "$(json_escape "$VERSION")",
  "build": "$(json_escape "$BUILD")",
  "minimum_macos": "$(json_escape "$MIN_OS")",
  "architectures": $(printf '%s' "$ARCHS_JSON"),
  "signing_authority": "$(json_escape "$SIGNING_AUTHORITY")",
  "team_id": "$(json_escape "$TEAM_ID")",
  "required_entitlements": $(printf '%s' "$REQUIRED_ENTITLEMENTS_JSON"),
  "required_files": $(printf '%s' "$REQUIRED_FILES_JSON"),
  "profile_status": "$(json_escape "$PROFILE_STATUS")",
  "profile_name": "$(json_escape "$PROFILE_NAME")",
  "profile_application_identifier": "$(json_escape "$PROFILE_APP_ID")",
  "profile_expiration": "$(json_escape "$PROFILE_EXPIRY")",
  "testflight_resigned": $(json_bool "$IS_TESTFLIGHT"),
  "created_at": "$(json_escape "$CREATED_AT")"
}
JSON

write_output verified true
write_output manifest_path "$MANIFEST"
write_output bundle_id "$BUNDLE_ID"
write_output version "$VERSION"
write_output build_number "$BUILD"
write_output signing_authority "$SIGNING_AUTHORITY"
write_output stage "$STAGE"

{
  echo "### EasyRelease Apple MAS Validate"
  echo ""
  echo "| 项 | 值 |"
  echo "|---|---|"
  echo "| 产物 | \`$(basename "$TARGET")\` |"
  echo "| 阶段 | $STAGE |"
  echo "| Bundle | $BUNDLE_ID $VERSION ($BUILD) |"
  echo "| 签名 | $SIGNING_AUTHORITY |"
  echo "| Manifest | \`$MANIFEST\` |"
} | append_summary

if [ "$STAGE" = "archive" ]; then
  ok "Archive 本地校验通过（开发签名 + 开发描述文件属预期）"
else
  ok "本地校验通过"
fi
