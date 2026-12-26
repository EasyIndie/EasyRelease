#!/usr/bin/env bash
# shellcheck disable=SC1091
# EasyRelease Play Version: 只读查询 Play versionCode 是否存在。

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../../lib/common.sh
source "$SCRIPT_DIR/../../lib/common.sh"

PACKAGE_NAME="${EASYRELEASE_PACKAGE_NAME:-}"
VERSION_CODE="${EASYRELEASE_VERSION_CODE:-}"
SERVICE_JSON="${EASYRELEASE_PLAY_SERVICE_ACCOUNT_JSON:-}"
OUTPUT_DIR="${EASYRELEASE_OUTPUT_DIR:-}"
DEBUG="${EASYRELEASE_DEBUG:-false}"
WORKSPACE="${GITHUB_WORKSPACE:-$PWD}"
RUNNER_TEMP_DIR="${RUNNER_TEMP:-${TMPDIR:-/tmp}}"

KEY_FILE=""
cleanup() { [ -n "$KEY_FILE" ] && rm -f "$KEY_FILE"; }
trap cleanup EXIT

[ -n "$PACKAGE_NAME" ] || die "package_name 不能为空"
[[ "$VERSION_CODE" =~ ^[0-9]+$ ]] || die "version_code 必须是数字:$VERSION_CODE"
[ -n "$SERVICE_JSON" ] || die "service_account_json 不能为空"
require_cmd ruby

KEY_FILE="$(mktemp "$RUNNER_TEMP_DIR/easyrelease-play-json.XXXXXX")"
chmod 600 "$KEY_FILE"
case "$SERVICE_JSON" in
  *'{'*) printf '%s' "$SERVICE_JSON" > "$KEY_FILE" ;;
  *) printf '%s' "$SERVICE_JSON" | openssl base64 -d -A > "$KEY_FILE" ;;
esac
[ -s "$KEY_FILE" ] || die "service_account_json 解析失败(需要原始 JSON 或 base64)"

note "EasyRelease Play Version"
printf '  package    : %s\n' "$PACKAGE_NAME"
printf '  versionCode: %s\n' "$VERSION_CODE"
if is_true "$DEBUG"; then
  printf '  ruby       : %s\n' "$(ruby --version 2>/dev/null || true)"
fi
end_note

RESULT="$(ruby "$SCRIPT_DIR/check.rb" "$PACKAGE_NAME" "$VERSION_CODE" "$KEY_FILE")"
case "$RESULT" in
  exists=true) EXISTS=true ;;
  exists=false) EXISTS=false ;;
  *) die "Play 查询返回异常:$RESULT" ;;
esac

OUT_DIR="${OUTPUT_DIR:-$WORKSPACE/easyrelease}"
mkdir -p "$OUT_DIR"
MANIFEST="$OUT_DIR/play-version-manifest.json"
CREATED_AT="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
cat > "$MANIFEST" <<JSON
{
  "schema": 1,
  "platform": "android",
  "type": "play-version",
  "status": "ok",
  "package_name": "$(json_escape "$PACKAGE_NAME")",
  "version_code": $(printf '%s' "$VERSION_CODE"),
  "exists": $EXISTS,
  "checked_at": "$(json_escape "$CREATED_AT")"
}
JSON
write_output exists "$EXISTS"
write_output manifest_path "$MANIFEST"
ok "versionCode $VERSION_CODE exists=$EXISTS ($MANIFEST)"
