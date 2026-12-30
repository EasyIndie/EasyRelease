#!/usr/bin/env bash
# shellcheck disable=SC1091
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/../../lib/common.sh"

PACKAGE_NAME="${EASYRELEASE_PACKAGE_NAME:-}"
AAB="$(abspath "${EASYRELEASE_AAB:-}")"
TRACK="${EASYRELEASE_TRACK:-internal}"
STATUS="${EASYRELEASE_RELEASE_STATUS:-completed}"
RELEASE_NOTES="${EASYRELEASE_RELEASE_NOTES:-}"
LANGUAGE="${EASYRELEASE_RELEASE_NOTES_LANGUAGE:-en-US}"
USER_FRACTION="${EASYRELEASE_USER_FRACTION:-}"
SERVICE_JSON="${EASYRELEASE_PLAY_SERVICE_ACCOUNT_JSON:-}"
VALIDATE_ONLY="${EASYRELEASE_VALIDATE_ONLY:-false}"
DRY_RUN="${EASYRELEASE_DRY_RUN:-false}"
OUTPUT_DIR="${EASYRELEASE_OUTPUT_DIR:-}"
DEBUG="${EASYRELEASE_DEBUG:-false}"
WORKSPACE="${GITHUB_WORKSPACE:-$PWD}"
RUNNER_TEMP_DIR="${RUNNER_TEMP:-${TMPDIR:-/tmp}}"

[ -n "$PACKAGE_NAME" ] || die "package_name 不能为空"
[ -f "$AAB" ] || die "AAB 不存在: $AAB"
case "$STATUS" in completed|draft|inProgress|halted) ;; *) die "非法 release_status: $STATUS" ;; esac
require_cmd ruby

OUT_DIR="${OUTPUT_DIR:-$WORKSPACE/easyrelease}"
mkdir -p "$OUT_DIR"
KEY_FILE="$(mktemp "$RUNNER_TEMP_DIR/easyrelease-play-json.XXXXXX")"
trap 'rm -f "$KEY_FILE"' EXIT

VALIDATE_FLAG=false
is_true "$VALIDATE_ONLY" && VALIDATE_FLAG=true
if is_true "$DRY_RUN"; then
  RESULT="$(ruby "$SCRIPT_DIR/publish.rb" --dry-run "$PACKAGE_NAME" "$AAB" "$TRACK" "$STATUS" "$LANGUAGE" "$RELEASE_NOTES" "$USER_FRACTION" "$OUT_DIR")"
else
  [ -n "$SERVICE_JSON" ] || die "service_account_json 不能为空"
  ruby -e 'require_relative "../../lib/play_client"; PlayClient.write_service_key(ARGV[0], ARGV[1])' "$SERVICE_JSON" "$KEY_FILE"
  RESULT="$(ruby "$SCRIPT_DIR/publish.rb" "$PACKAGE_NAME" "$AAB" "$TRACK" "$STATUS" "$LANGUAGE" "$RELEASE_NOTES" "$USER_FRACTION" "$KEY_FILE" "$OUT_DIR" "$VALIDATE_FLAG")"
fi

VERSION_CODE="$(printf '%s\n' "$RESULT" | sed -n 's/^version_code=//p' | head -1)"
TRACK_OUT="$(printf '%s\n' "$RESULT" | sed -n 's/^track=//p' | head -1)"
STATUS_OUT="$(printf '%s\n' "$RESULT" | sed -n 's/^status=//p' | head -1)"
MANIFEST="$OUT_DIR/play-publish-manifest.json"
write_output version_code "$VERSION_CODE"
write_output track "${TRACK_OUT:-$TRACK}"
write_output status "${STATUS_OUT:-$STATUS}"
write_output manifest_path "$MANIFEST"
ok "Play publish: versionCode=$VERSION_CODE track=${TRACK_OUT:-$TRACK} status=${STATUS_OUT:-$STATUS}"
