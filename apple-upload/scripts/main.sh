#!/usr/bin/env bash
# shellcheck disable=SC1091
# EasyRelease Apple Upload:用 App Store Connect API Key 校验/上传 IPA 或 PKG。
# 由 apple-upload/action.yml 调用;输入通过 EASYRELEASE_* 环境变量传入。

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../../lib/common.sh
source "$SCRIPT_DIR/../../lib/common.sh"

ARTIFACT_INPUT="${EASYRELEASE_ARTIFACT:-}"
PLATFORM_INPUT="${EASYRELEASE_PLATFORM:-auto}"
ASC_KEY_ID="${EASYRELEASE_ASC_KEY_ID:-}"
ASC_ISSUER_ID="${EASYRELEASE_ASC_ISSUER_ID:-}"
ASC_KEY_P8="${EASYRELEASE_ASC_KEY_P8:-}"
DO_VALIDATE="${EASYRELEASE_VALIDATE:-true}"
DO_UPLOAD="${EASYRELEASE_UPLOAD:-true}"
DRY_RUN="${EASYRELEASE_DRY_RUN:-false}"
OUTPUT_DIR="${EASYRELEASE_OUTPUT_DIR:-}"
DEBUG="${EASYRELEASE_DEBUG:-false}"
WORKSPACE="${GITHUB_WORKSPACE:-$PWD}"
RUNNER_TEMP_DIR="${RUNNER_TEMP:-${TMPDIR:-/tmp}}"

KEY_DIR=""
LOG_DIR=""
cleanup() {
  if [ -n "$LOG_DIR" ]; then rm -rf "$LOG_DIR"; fi
  if [ -n "$KEY_DIR" ]; then rm -rf "$KEY_DIR"; fi
  easyrelease_cleanup_temp
}
trap cleanup EXIT

[ -n "$ARTIFACT_INPUT" ] || die "artifact 不能为空"
ARTIFACT="$(abspath "$ARTIFACT_INPUT")"
[ -f "$ARTIFACT" ] || die "产物不存在:$ARTIFACT"

case "$ARTIFACT" in
  *.ipa) KIND="ipa"; DERIVED_PLATFORM="ios" ;;
  *.pkg) KIND="pkg"; DERIVED_PLATFORM="osx" ;;
  *) die "只支持已签名的 .ipa 或 .pkg:$ARTIFACT" ;;
esac

if [ "$PLATFORM_INPUT" = "auto" ] || [ -z "$PLATFORM_INPUT" ]; then
  PLATFORM="$DERIVED_PLATFORM"
else
  case "$PLATFORM_INPUT" in
    ios|osx) PLATFORM="$PLATFORM_INPUT" ;;
    *) die "platform 只能是 auto / ios / osx,当前:$PLATFORM_INPUT" ;;
  esac
fi

if is_true "$DRY_RUN"; then
  if command -v xcrun >/dev/null 2>&1; then
    xcrun --find altool >/dev/null 2>&1 || warn "未找到 altool(dry-run 继续)"
  fi
else
  [ "$(uname -s)" = "Darwin" ] || die "Apple 上传只能在 macOS 上执行"
  xcrun --find altool >/dev/null 2>&1 || die "未找到 altool(需要完整 Xcode)"
  [ -n "$ASC_KEY_ID" ] || die "缺少 asc_key_id"
  [ -n "$ASC_ISSUER_ID" ] || die "缺少 asc_issuer_id"
  [ -n "$ASC_KEY_P8" ] || die "缺少 asc_key_p8"
fi

note "EasyRelease Apple Upload"
printf '  artifact   : %s\n' "$ARTIFACT"
printf '  kind       : %s\n' "$KIND"
printf '  platform   : %s\n' "$PLATFORM"
printf '  validate   : %s\n' "$(is_true "$DO_VALIDATE" && echo true || echo false)"
printf '  upload     : %s\n' "$(is_true "$DO_UPLOAD" && echo true || echo false)"
printf '  dry_run    : %s\n' "$(is_true "$DRY_RUN" && echo true || echo false)"
if is_true "$DEBUG"; then
  printf '  runner os  : %s\n' "$(uname -srm)"
  printf '  xcode      : %s\n' "$(xcodebuild -version 2>/dev/null | sed -n '1p' || true)"
fi
end_note

VALIDATED=""
UPLOADED=false
DELIVERY_UUID=""
REQUEST_UUID=""
STATUS="ok"

if is_true "$DRY_RUN"; then
  STATUS="dry-run"
  if is_true "$DO_UPLOAD"; then UPLOADED=false; fi
else
  KEY_DIR="$(mktemp -d "$RUNNER_TEMP_DIR/easyrelease-asc.XXXXXX")"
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
  [ -s "$KEY_FILE" ] || die "asc_key_p8 解析失败(需要 PEM 或 base64)"

  # 新版 altool 支持 --api-key/--api-issuer/--p8-file-path;旧版使用 --apiKey/--apiIssuer,
  # 且从 ~/.appstoreconnect/private_keys/ 读取 AuthKey_<id>.p8。
  LEGACY=0
  if ! xcrun altool --help 2>&1 | grep -q -- '--api-key'; then
    LEGACY=1
    mkdir -p "$HOME/.appstoreconnect/private_keys"
    cp "$KEY_FILE" "$HOME/.appstoreconnect/private_keys/AuthKey_${ASC_KEY_ID}.p8"
    chmod 600 "$HOME/.appstoreconnect/private_keys/AuthKey_${ASC_KEY_ID}.p8"
  fi

  ALT_AUTH=()
  if [ "$LEGACY" -eq 1 ]; then
    ALT_AUTH=(-t "$PLATFORM" --apiKey "$ASC_KEY_ID" --apiIssuer "$ASC_ISSUER_ID")
  else
    ALT_AUTH=(--api-key "$ASC_KEY_ID" --api-issuer "$ASC_ISSUER_ID" --p8-file-path "$KEY_FILE")
    # 新版 altool:ipa 沿用已实测的 -t ios;.pkg 不带 -t 的链路已在 Xcode 27 实测。
    if [ "$KIND" = "ipa" ]; then
      ALT_AUTH=(-t "$PLATFORM" "${ALT_AUTH[@]}")
    fi
  fi

  LOG_DIR="$(mktemp -d "$RUNNER_TEMP_DIR/easyrelease-altool.XXXXXX")"
  LOG_FILE="$LOG_DIR/altool.log"

  if is_true "$DO_VALIDATE"; then
    note "验证($KIND / $PLATFORM)"
    xcrun altool --validate-app -f "$ARTIFACT" "${ALT_AUTH[@]}" 2>&1 | tee -a "$LOG_FILE"
    VALIDATED="true"
    end_note
  fi

  if is_true "$DO_UPLOAD"; then
    note "上传($KIND / $PLATFORM)"
    xcrun altool --upload-app -f "$ARTIFACT" "${ALT_AUTH[@]}" 2>&1 | tee -a "$LOG_FILE"
    UPLOADED=true
    end_note
  fi

  if [ -f "$LOG_FILE" ]; then
    DELIVERY_UUID="$(sed -n 's/.*[Dd]elivery UUID:[[:space:]]*//p' "$LOG_FILE" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]].*$//' -e "s/['\"]//g" | head -n 1)"
    REQUEST_UUID="$(sed -n 's/.*[Rr]equest UUID:[[:space:]]*//p' "$LOG_FILE" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]].*$//' -e "s/['\"]//g" | head -n 1)"
  fi
fi

OUT_DIR="${OUTPUT_DIR:-$WORKSPACE/easyrelease}"
mkdir -p "$OUT_DIR"
MANIFEST="$OUT_DIR/apple-upload-manifest.json"
CREATED_AT="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
XCODE_VERSION="$(xcodebuild -version 2>/dev/null | sed -n '1p' || true)"
SHA="$(sha256_of "$ARTIFACT")"

cat > "$MANIFEST" <<EOF
{
  "schema": 1,
  "platform": "apple",
  "type": "upload",
  "status": "$(json_escape "$STATUS")",
  "artifact": "$(json_escape "$ARTIFACT")",
  "artifact_kind": "$(json_escape "$KIND")",
  "upload_platform": "$(json_escape "$PLATFORM")",
  "validate_requested": $(json_bool "$DO_VALIDATE"),
  "upload_requested": $(json_bool "$DO_UPLOAD"),
  "dry_run": $(json_bool "$DRY_RUN"),
  "validated": $(if [ "$VALIDATED" = "true" ]; then echo true; else echo false; fi),
  "uploaded": $(json_bool "$UPLOADED"),
  "delivery_uuid": "$(json_escape "$DELIVERY_UUID")",
  "request_uuid": "$(json_escape "$REQUEST_UUID")",
  "sha256": "$(json_escape "$SHA")",
  "toolchain": {
    "xcode": "$(json_escape "$XCODE_VERSION")"
  },
  "created_at": "$(json_escape "$CREATED_AT")"
}
EOF

write_output artifact "$ARTIFACT"
write_output platform "$PLATFORM"
write_output validated "$VALIDATED"
write_output uploaded "$UPLOADED"
write_output delivery_uuid "$DELIVERY_UUID"
write_output request_uuid "$REQUEST_UUID"
write_output manifest_path "$MANIFEST"

{
  echo "### EasyRelease Apple Upload"
  echo ""
  echo "| 项 | 值 |"
  echo "|---|---|"
  echo "| 产物 | \`$(basename "$ARTIFACT")\` |"
  echo "| 平台 | $PLATFORM |"
  echo "| 校验 | ${VALIDATED:-—} |"
  echo "| 上传 | $UPLOADED |"
  echo "| SHA-256 | \`$SHA\` |"
  echo "| Manifest | \`$MANIFEST\` |"
} | append_summary

ok "完成:$MANIFEST"
