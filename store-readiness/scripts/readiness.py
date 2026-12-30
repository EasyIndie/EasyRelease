#!/usr/bin/env python3
"""Offline validation for fastlane-style Play/Apple store metadata.

No network, no upload, no store writes. All limits/layouts are generic.
"""

import json
import os
import struct
import sys

MAX_TEXT = {
    "play": {"title": 30, "short_description": 80, "full_description": 4000},
    "apple": {
        "name": 30,
        "subtitle": 30,
        "keywords": 100,
        "promotional_text": 170,
        "description": 4000,
        "release_notes": 4000,
        "support_url": 200,
        "marketing_url": 200,
    },
}
MAX_IMAGE_BYTES = {
    "icon.png": 1 * 1024 * 1024,
    "featureGraphic.png": 15 * 1024 * 1024,
    "screenshot": 8 * 1024 * 1024,
}


def is_true(value):
    return str(value or "").strip().lower() in {"1", "true", "yes", "on"}


def png_info(path):
    data = open(path, "rb").read()
    if len(data) < 24 or data[:8] != b"\x89PNG\r\n\x1a\n" or data[12:16] != b"IHDR":
        raise ValueError("不是合法 PNG 或缺少 IHDR")
    width, height = struct.unpack(">II", data[16:24])
    return width, height, len(data)


class Checker:
    def __init__(self):
        self.errors = []
        self.warnings = []
        self.results = {}

    def error(self, message):
        self.errors.append(message)

    def warn(self, message):
        self.warnings.append(message)

    def check_text(self, path, label, max_len, required=True):
        if not os.path.isfile(path):
            if required:
                self.error(f"{label}: 文件不存在: {path}")
            return
        value = open(path, encoding="utf-8").read().strip()
        if required and not value:
            self.error(f"{label}: 文件为空")
        if max_len and len(value) > max_len:
            self.error(f"{label}: 长度 {len(value)} 超过上限 {max_len}")
        elif value:
            self.results.setdefault("texts", {})[label] = len(value)

    def check_png(self, path, label, expected_size=None, max_bytes=None):
        if not os.path.isfile(path):
            self.error(f"{label}: 文件不存在: {path}")
            return
        try:
            width, height, size = png_info(path)
        except Exception as error:
            self.error(f"{label}: {error}: {path}")
            return
        if expected_size and (width, height) != expected_size:
            self.error(f"{label}: 尺寸 {width}x{height},期望 {expected_size[0]}x{expected_size[1]}")
        if max_bytes and size > max_bytes:
            self.error(f"{label}: 大小 {size} 超过上限 {max_bytes}")
        self.results.setdefault("images", {})[label] = {
            "width": width,
            "height": height,
            "bytes": size,
        }


def discover_locales(root, configured):
    if configured:
        return configured
    if not os.path.isdir(root):
        return []
    return sorted(
        name
        for name in os.listdir(root)
        if os.path.isdir(os.path.join(root, name))
        and name not in {"images", "screenshots"}
        and not name.startswith(".")
    )


def check_play(checker, root, configured_locales, min_shots, max_shots, shot_size):
    if not os.path.isdir(root):
        checker.error(f"play_dir 不存在: {root}")
        return
    locales = discover_locales(root, configured_locales)
    if not locales:
        checker.error(f"play_dir 下没有 locale 子目录: {root}")
    for locale in locales:
        base = os.path.join(root, locale)
        for key, max_len in MAX_TEXT["play"].items():
            checker.check_text(os.path.join(base, f"{key}.txt"), f"play/{locale}/{key}", max_len)
        images = os.path.join(base, "images")
        checker.check_png(
            os.path.join(images, "icon.png"),
            f"play/{locale}/icon.png",
            (512, 512),
            MAX_IMAGE_BYTES["icon.png"],
        )
        checker.check_png(
            os.path.join(images, "featureGraphic.png"),
            f"play/{locale}/featureGraphic.png",
            (1024, 500),
            MAX_IMAGE_BYTES["featureGraphic.png"],
        )
        tv_banner = os.path.join(images, "tvBanner.png")
        if os.path.isfile(tv_banner):
            checker.check_png(
                tv_banner,
                f"play/{locale}/images/tvBanner.png",
                (1280, 720),
                MAX_IMAGE_BYTES["featureGraphic.png"],
            )
        for optional_dir in ("tenInchScreenshots", "tvScreenshots"):
            optional_path = os.path.join(images, optional_dir)
            if os.path.isdir(optional_path):
                for name in sorted(n for n in os.listdir(optional_path) if n.lower().endswith(".png")):
                    checker.check_png(
                        os.path.join(optional_path, name),
                        f"play/{locale}/images/{optional_dir}/{name}",
                        None,
                        MAX_IMAGE_BYTES["screenshot"],
                    )
        shots_dir = os.path.join(images, "phoneScreenshots")
        shots = []
        if os.path.isdir(shots_dir):
            shots = sorted(
                name for name in os.listdir(shots_dir) if name.lower().endswith(".png")
            )
        if not (min_shots <= len(shots) <= max_shots):
            checker.error(
                f"play/{locale}/images/phoneScreenshots: 数量 {len(shots)},要求 {min_shots}–{max_shots}"
            )
        expected = None
        if shot_size:
            try:
                w, h = shot_size.lower().split("x", 1)
                expected = (int(w), int(h))
            except Exception:
                checker.error(f"play_screenshot_size 格式应为 WxH: {shot_size}")
        for name in shots:
            checker.check_png(
                os.path.join(shots_dir, name),
                f"play/{locale}/images/phoneScreenshots/{name}",
                expected,
                MAX_IMAGE_BYTES["screenshot"],
            )
        checker.results.setdefault("play", {})[locale] = {"screenshots": len(shots)}


def check_apple(checker, root, configured_locales, min_shots, max_shots, required_files):
    if not os.path.isdir(root):
        checker.error(f"apple_dir 不存在: {root}")
        return
    locales = discover_locales(root, configured_locales)
    if not locales:
        checker.error(f"apple_dir 下没有 locale 子目录: {root}")
    for locale in locales:
        base = os.path.join(root, locale)
        for key in required_files:
            max_len = MAX_TEXT["apple"].get(key)
            checker.check_text(os.path.join(base, f"{key}.txt"), f"apple/{locale}/{key}", max_len)
        for key, max_len in MAX_TEXT["apple"].items():
            if key not in required_files:
                path = os.path.join(base, f"{key}.txt")
                if os.path.isfile(path):
                    checker.check_text(path, f"apple/{locale}/{key}", max_len, required=False)
        shots_dir = os.path.join(base, "screenshots")
        if not os.path.isdir(shots_dir) and min_shots > 0:
            checker.error(f"apple/{locale}/screenshots 不存在")
            shots = []
        else:
            shots = sorted(
                name for name in os.listdir(shots_dir) if name.lower().endswith(".png")
            ) if os.path.isdir(shots_dir) else []
        if not (min_shots <= len(shots) <= max_shots):
            checker.error(
                f"apple/{locale}/screenshots: 数量 {len(shots)},要求 {min_shots}–{max_shots}"
            )
        for name in shots:
            checker.check_png(
                os.path.join(shots_dir, name),
                f"apple/{locale}/screenshots/{name}",
                None,
                MAX_IMAGE_BYTES["screenshot"],
            )
        checker.results.setdefault("apple", {})[locale] = {"screenshots": len(shots)}


def main():
    play_dir = os.environ.get("EASYRELEASE_PLAY_DIR", "").strip()
    apple_dir = os.environ.get("EASYRELEASE_APPLE_DIR", "").strip()
    if not play_dir and not apple_dir:
        print("::error::play_dir 与 apple_dir 至少提供一个", file=sys.stderr)
        raise SystemExit(2)
    configured = [
        item.strip() for item in os.environ.get("EASYRELEASE_LOCALES", "").split(",") if item.strip()
    ]
    checker = Checker()
    if play_dir:
        check_play(
            checker,
            play_dir,
            configured,
            int(os.environ.get("EASYRELEASE_MIN_PLAY_SHOTS", "4")),
            int(os.environ.get("EASYRELEASE_MAX_PLAY_SHOTS", "8")),
            os.environ.get("EASYRELEASE_PLAY_SHOT_SIZE", "").strip(),
        )
    if apple_dir:
        required = [
            item.strip()
            for item in os.environ.get(
                "EASYRELEASE_APPLE_REQUIRED", "name,description,keywords,support_url"
            ).split(",")
            if item.strip()
        ]
        check_apple(
            checker,
            apple_dir,
            configured,
            int(os.environ.get("EASYRELEASE_MIN_APPLE_SHOTS", "0")),
            int(os.environ.get("EASYRELEASE_MAX_APPLE_SHOTS", "10")),
            required,
        )
    ok = not checker.errors
    workspace = os.environ.get("GITHUB_WORKSPACE", os.getcwd())
    out_dir = os.environ.get("EASYRELEASE_OUTPUT_DIR", "") or os.path.join(workspace, "easyrelease")
    os.makedirs(out_dir, exist_ok=True)
    manifest_path = os.path.join(out_dir, "store-readiness-manifest.json")
    manifest = {
        "schema": 1,
        "type": "store-readiness",
        "status": "ok" if ok else "failed",
        "ok": ok,
        "error_count": len(checker.errors),
        "warning_count": len(checker.warnings),
        "errors": checker.errors,
        "warnings": checker.warnings,
        "results": checker.results,
    }
    with open(manifest_path, "w", encoding="utf-8") as handle:
        json.dump(manifest, handle, ensure_ascii=False, indent=2, sort_keys=True)
        handle.write("\n")
    for message in checker.warnings:
        print(f"::warning::{message}")
    for message in checker.errors:
        print(f"::error::{message}")
    output = os.environ.get("GITHUB_OUTPUT")
    if output:
        with open(output, "a", encoding="utf-8") as handle:
            handle.write(f"manifest_path={manifest_path}\n")
            handle.write(f"ok={'true' if ok else 'false'}\n")
            handle.write(f"error_count={len(checker.errors)}\n")
            handle.write(f"warning_count={len(checker.warnings)}\n")
    print(f"store readiness: {'PASS' if ok else 'FAIL'} ({len(checker.errors)} errors, {len(checker.warnings)} warnings)")
    if not ok:
        raise SystemExit(1)


if __name__ == "__main__":
    main()
