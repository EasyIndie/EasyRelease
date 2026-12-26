#!/usr/bin/env bash
# shellcheck disable=SC2015
# 本地自测:离线 store-readiness 校验(不需要证书/网络)。
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
pass=0
fail=0
ok() { printf '  ✅ %s\n' "$*"; pass=$((pass + 1)); }
bad() { printf '  ❌ %s\n' "$*"; fail=$((fail + 1)); }

python3 - "$TMP" <<'PY'
import os, struct, sys, zlib

def png(path, width, height, color=b"\x00\x00\x00\x00"):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    raw = b"".join(b"\x00" + color * width for _ in range(height))
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xffffffff)
    data = b"\x89PNG\r\n\x1a\n"
    data += chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0))
    data += chunk(b"IDAT", zlib.compress(raw))
    data += chunk(b"IEND", b"")
    open(path, "wb").write(data)

root = os.path.join(sys.argv[1], "play", "en-US")
os.makedirs(os.path.join(root, "images", "phoneScreenshots"), exist_ok=True)
open(os.path.join(root, "title.txt"), "w").write("Example App")
open(os.path.join(root, "short_description.txt"), "w").write("Short description")
open(os.path.join(root, "full_description.txt"), "w").write("Full description")
png(os.path.join(root, "images", "icon.png"), 512, 512)
png(os.path.join(root, "images", "featureGraphic.png"), 1024, 500)
for i in range(4):
    png(os.path.join(root, "images", "phoneScreenshots", f"0{i+1}.png"), 1080, 2400)
apple = os.path.join(sys.argv[1], "apple", "en-US")
os.makedirs(os.path.join(apple, "screenshots"), exist_ok=True)
for name, value in [("name", "Example App"), ("description", "Description"), ("keywords", "a,b"), ("support_url", "https://example.com/support")]:
    open(os.path.join(apple, f"{name}.txt"), "w").write(value)
png(os.path.join(apple, "screenshots", "01.png"), 1284, 2778)
PY

OUT="$TMP/out.txt"
if env GITHUB_OUTPUT="$OUT" GITHUB_WORKSPACE="$TMP" \
  EASYRELEASE_PLAY_DIR="$TMP/play" EASYRELEASE_APPLE_DIR="$TMP/apple" \
  EASYRELEASE_PLAY_SHOT_SIZE=1080x2400 EASYRELEASE_MIN_APPLE_SHOTS=1 \
  EASYRELEASE_OUTPUT_DIR="$TMP/manifest" \
  python3 "$ROOT/store-readiness/scripts/readiness.py" >/dev/null; then
  ok "正例通过"
  grep -qx 'ok=true' "$OUT" && ok "outputs ok=true" || bad "outputs ok"
  python3 - "$TMP/manifest/store-readiness-manifest.json" <<'PY' && ok "manifest 合法" || bad "manifest"
import json, sys
m = json.load(open(sys.argv[1]))
assert m["ok"] is True and m["error_count"] == 0, m
assert m["results"]["play"]["en-US"]["screenshots"] == 4, m
PY
else
  bad "正例执行失败"
fi

# 超长标题应失败
python3 - "$TMP" <<'PY'
import sys
open(sys.argv[1] + "/play/en-US/title.txt", "w").write("x" * 40)
PY
if env GITHUB_WORKSPACE="$TMP" EASYRELEASE_PLAY_DIR="$TMP/play" \
  EASYRELEASE_OUTPUT_DIR="$TMP/bad-manifest" \
  python3 "$ROOT/store-readiness/scripts/readiness.py" >/dev/null 2>&1; then
  bad "超长标题应失败"
else
  ok "超长标题按预期失败"
fi

echo ""
echo "通过 $pass 项,失败 $fail 项"
[ "$fail" -eq 0 ]
