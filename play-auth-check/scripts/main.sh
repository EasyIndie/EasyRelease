#!/usr/bin/env bash
# shellcheck disable=SC1091
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/../../lib/common.sh"

PACKAGE_NAME="${EASYRELEASE_PACKAGE_NAME:-}"
SERVICE_JSON="${EASYRELEASE_PLAY_SERVICE_ACCOUNT_JSON:-}"
OUTPUT_DIR="${EASYRELEASE_OUTPUT_DIR:-}"
DEBUG="${EASYRELEASE_DEBUG:-false}"
WORKSPACE="${GITHUB_WORKSPACE:-$PWD}"
RUNNER_TEMP_DIR="${RUNNER_TEMP:-${TMPDIR:-/tmp}}"
[ -n "$PACKAGE_NAME" ] || die "package_name 不能为空"
[ -n "$SERVICE_JSON" ] || die "service_account_json 不能为空"
require_cmd ruby
OUT_DIR="${OUTPUT_DIR:-$WORKSPACE/easyrelease}"; mkdir -p "$OUT_DIR"
KEY_FILE="$(mktemp "$RUNNER_TEMP_DIR/easyrelease-play-json.XXXXXX")"
trap 'rm -f "$KEY_FILE"' EXIT
ruby -e 'require_relative "../../lib/play_client"; PlayClient.write_service_key(ARGV[0], ARGV[1])' "$SERVICE_JSON" "$KEY_FILE"
RESULT="$(ruby "$SCRIPT_DIR/check.rb" "$PACKAGE_NAME" "$KEY_FILE" "$OUT_DIR")"
OK="$(printf '%s\n' "$RESULT" | sed -n 's/^ok=//p' | head -1)"
STORE_PRESENCE="$(printf '%s\n' "$RESULT" | sed -n 's/^store_presence=//p' | head -1)"
MANIFEST="$OUT_DIR/play-auth-check-manifest.json"
write_output ok "$OK"
write_output store_presence "$STORE_PRESENCE"
write_output manifest_path "$MANIFEST"
ok "Play auth: ok=$OK store_presence=$STORE_PRESENCE"
