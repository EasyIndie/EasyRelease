#!/usr/bin/env bash
# shellcheck disable=SC1091
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/../../lib/common.sh"
[ -n "${EASYRELEASE_BUNDLE_ID:-}" ] || die "bundle_id 不能为空"
[ -n "${EASYRELEASE_VERSION:-}" ] || die "version 不能为空"
[ -n "${EASYRELEASE_ASC_KEY_ID:-}" ] && [ -n "${EASYRELEASE_ASC_ISSUER_ID:-}" ] && [ -n "${EASYRELEASE_ASC_KEY_P8:-}" ] || die "缺少 ASC API 凭据"
require_cmd python3
python3 "$SCRIPT_DIR/sync.py"
