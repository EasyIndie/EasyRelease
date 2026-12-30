#!/usr/bin/env bash
# shellcheck disable=SC1091
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/../../lib/common.sh"

PACKAGE_NAME="${EASYRELEASE_PACKAGE_NAME:-}"
LANGUAGE="${EASYRELEASE_LANGUAGE:-zh-CN}"
PLAY_DIR="${EASYRELEASE_PLAY_DIR:-}"
SERVICE_JSON="${EASYRELEASE_PLAY_SERVICE_ACCOUNT_JSON:-}"
VALIDATE_ONLY="${EASYRELEASE_VALIDATE_ONLY:-false}"
DRY_RUN="${EASYRELEASE_DRY_RUN:-false}"
OUTPUT_DIR="${EASYRELEASE_OUTPUT_DIR:-}"
DEBUG="${EASYRELEASE_DEBUG:-false}"
WORKSPACE="${GITHUB_WORKSPACE:-$PWD}"
RUNNER_TEMP_DIR="${RUNNER_TEMP:-${TMPDIR:-/tmp}}"
[ -n "$PACKAGE_NAME" ] || die "package_name 不能为空"
require_cmd ruby
OUT_DIR="${OUTPUT_DIR:-$WORKSPACE/easyrelease}"; mkdir -p "$OUT_DIR"
KEY_FILE="$(mktemp "$RUNNER_TEMP_DIR/easyrelease-play-json.XXXXXX")"
trap 'rm -f "$KEY_FILE"' EXIT
VALIDATE_FLAG=false; is_true "$VALIDATE_ONLY" && VALIDATE_FLAG=true
if ! is_true "$DRY_RUN"; then
  [ -n "$SERVICE_JSON" ] || die "service_account_json 不能为空"
  ruby -e 'require_relative "../../lib/play_client"; PlayClient.write_service_key(ARGV[0], ARGV[1])' "$SERVICE_JSON" "$KEY_FILE"
fi
RESULT="$(ruby "$SCRIPT_DIR/listing.rb" \
  "$PACKAGE_NAME" "$LANGUAGE" "$PLAY_DIR" \
  "${EASYRELEASE_TITLE:-}" "${EASYRELEASE_TITLE_FILE:-}" \
  "${EASYRELEASE_SHORT_DESCRIPTION:-}" "${EASYRELEASE_SHORT_DESCRIPTION_FILE:-}" \
  "${EASYRELEASE_FULL_DESCRIPTION:-}" "${EASYRELEASE_FULL_DESCRIPTION_FILE:-}" \
  "${EASYRELEASE_ICON:-}" "${EASYRELEASE_FEATURE_GRAPHIC:-}" \
  "${EASYRELEASE_PHONE_SCREENSHOTS_DIR:-}" "${EASYRELEASE_TEN_INCH_SCREENSHOTS_DIR:-}" \
  "${EASYRELEASE_TV_SCREENSHOTS_DIR:-}" "${EASYRELEASE_TV_BANNER:-}" \
  "$(is_true "${EASYRELEASE_REPLACE_IMAGES:-true}" && echo true || echo false)" \
  "$KEY_FILE" "$OUT_DIR" "$VALIDATE_FLAG" "$(is_true "$DRY_RUN" && echo true || echo false)")"
UPLOADED="$(printf '%s\n' "$RESULT" | sed -n 's/^uploaded_count=//p' | head -1)"
MANIFEST="$OUT_DIR/play-store-listing-manifest.json"
write_output uploaded_count "${UPLOADED:-0}"
write_output manifest_path "$MANIFEST"
ok "Play store listing updated: uploaded_count=${UPLOADED:-0}"
