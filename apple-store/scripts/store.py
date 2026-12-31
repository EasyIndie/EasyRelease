#!/usr/bin/env python3
"""Read-only App Store Connect queries: builds and draft readiness. No writes."""

import json
import os
import shutil
import sys

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "..", "lib"))
from asc_client import Client, die, write_key_file  # noqa: E402


def is_true(value):
    return str(value or "").strip().lower() in {"1", "true", "yes", "on"}


def app_for_bundle(client, bundle_id):
    matches = [
        app
        for app in client.get_all("/apps", {"limit": 200})
        if app.get("attributes", {}).get("bundleId") == bundle_id
    ]
    if len(matches) != 1:
        die(f"期望恰好一个 bundleId={bundle_id} 的 App,实际 {len(matches)} 个")
    return matches[0]


def build_summary(client, build):
    attrs = build.get("attributes", {})
    marketing = ""
    platform = ""
    try:
        response = client.call("GET", f"/builds/{build['id']}/preReleaseVersion")
        pre = response.get("data") or {}
        marketing = pre.get("attributes", {}).get("version", "")
        platform = pre.get("attributes", {}).get("platform", "")
    except SystemExit:
        pass
    return {
        "id": build["id"],
        "marketing": marketing,
        "platform": platform,
        "build": attrs.get("version", ""),
        "state": attrs.get("processingState", ""),
        "uploaded": attrs.get("uploadedDate", ""),
        "expired": attrs.get("expired"),
        "expiration": attrs.get("expirationDate"),
    }


def list_builds(client, app_id):
    builds = client.get_all(f"/apps/{app_id}/builds", {"limit": 50})
    return [build_summary(client, build) for build in builds]


def readiness(client, app_id, platforms, version_filter):
    versions = client.get_all(f"/apps/{app_id}/appStoreVersions", {"limit": 50})
    rows = []
    seen_platforms = set()
    for item in versions:
        attrs = item.get("attributes", {})
        platform = attrs.get("platform", "")
        if platform not in platforms:
            continue
        if attrs.get("appStoreState") != "PREPARE_FOR_SUBMISSION":
            continue
        if version_filter and attrs.get("versionString") != version_filter:
            continue
        seen_platforms.add(platform)
        detail = client.get_one(
            f"/appStoreVersions/{item['id']}",
            {
                "include": "appStoreReviewDetail,build,appStoreVersionLocalizations",
            },
        )
        included = detail.get("included", [])
        review = next(
            (entry["attributes"] for entry in included if entry.get("type") == "appStoreReviewDetails"),
            {},
        )
        missing = [
            key
            for key in ("contactEmail", "contactPhone", "contactFirstName", "contactLastName")
            if not review.get(key)
        ]
        if not any(entry.get("type") == "builds" for entry in included):
            missing.append("build")
        locales = [
            entry["attributes"]
            for entry in included
            if entry.get("type") == "appStoreVersionLocalizations"
        ]
        if not locales:
            missing.append("localizations")
        for loc in locales:
            locale = loc.get("locale", "?")
            for key in ("description", "supportUrl"):
                if not loc.get(key):
                    missing.append(f"{locale}.{key}")
        rows.append(
            {
                "platform": platform,
                "version": attrs.get("versionString", ""),
                "id": item["id"],
                "missing": missing,
            }
        )
    return rows, seen_platforms


def main():
    mode = os.environ.get("EASYRELEASE_STORE_MODE", "").strip()
    if mode not in {"builds", "readiness"}:
        die("mode 只能是 builds 或 readiness")
    bundle_id = os.environ.get("EASYRELEASE_BUNDLE_ID", "").strip()
    if not bundle_id:
        die("bundle_id 不能为空")
    key_id = os.environ.get("EASYRELEASE_ASC_KEY_ID", "")
    issuer = os.environ.get("EASYRELEASE_ASC_ISSUER_ID", "")
    key_p8 = os.environ.get("EASYRELEASE_ASC_KEY_P8", "")
    if not key_id or not issuer or not key_p8:
        die("需要 asc_key_id / asc_issuer_id / asc_key_p8")
    platforms = [
        item.strip()
        for item in os.environ.get("EASYRELEASE_PLATFORMS", "IOS,MAC_OS").split(",")
        if item.strip()
    ]
    version_filter = os.environ.get("EASYRELEASE_VERSION", "").strip()
    build_filter = os.environ.get("EASYRELEASE_BUILD_NUMBER", "").strip()
    require_build = is_true(os.environ.get("EASYRELEASE_REQUIRE_BUILD", "false"))
    require_platforms = is_true(os.environ.get("EASYRELEASE_REQUIRE_PLATFORMS", "true"))
    workspace = os.environ.get("GITHUB_WORKSPACE", os.getcwd())
    out_dir = os.environ.get("EASYRELEASE_OUTPUT_DIR", "") or os.path.join(
        workspace, "easyrelease"
    )
    os.makedirs(out_dir, exist_ok=True)

    key_dir, key_path = write_key_file(key_id, key_p8)
    try:
        client = Client(issuer, key_id, key_path)
        app = app_for_bundle(client, bundle_id)
        app_id = app["id"]
        if mode == "builds":
            builds = list_builds(client, app_id)
            matched = [
                row
                for row in builds
                if (not version_filter or row["marketing"] == version_filter)
                and (not build_filter or row["build"] == build_filter)
            ]
            selected = matched[0] if matched else None
            ok = not (require_build and not selected)
            build_id = selected["id"] if selected else ""
            build_state = selected["state"] if selected else ""
            data = {
                "builds": builds,
                "matched_builds": matched,
                "filter_version": version_filter,
                "filter_build_number": build_filter,
                "build_id": build_id,
                "build_state": build_state,
            }
            for row in builds:
                print(
                    f"build {row['id']} | platform {row['platform']} | "
                    f"marketing {row['marketing']} | build {row['build']} | "
                    f"state {row['state']} | uploaded {row['uploaded']} | "
                    f"expired {row['expired']} | expires {row['expiration']}"
                )
            if selected:
                print(f"matched build: {selected['id']} ({selected['marketing']} / {selected['build']})")
        else:
            rows, seen = readiness(client, app_id, platforms, version_filter)
            missing_any = any(row["missing"] for row in rows)
            missing_platforms = [p for p in platforms if p not in seen]
            ok = not missing_any and (not require_platforms or not missing_platforms)
            data = {
                "drafts": rows,
                "missingPlatforms": missing_platforms,
                "build_id": "",
                "build_state": "",
            }
            print(json.dumps(data, ensure_ascii=False, sort_keys=True))
    finally:
        shutil.rmtree(key_dir, ignore_errors=True)

    manifest_path = os.path.join(out_dir, "apple-store-manifest.json")
    manifest = {
        "schema": 1,
        "platform": "apple",
        "type": "store",
        "mode": mode,
        "status": "ok" if ok else "missing",
        "bundle_id": bundle_id,
        "ok": ok,
        **data,
    }
    with open(manifest_path, "w", encoding="utf-8") as handle:
        json.dump(manifest, handle, ensure_ascii=False, indent=2, sort_keys=True)
        handle.write("\n")
    output = os.environ.get("GITHUB_OUTPUT")
    if output:
        with open(output, "a", encoding="utf-8") as handle:
            handle.write(f"manifest_path={manifest_path}\n")
            handle.write(f"ok={'true' if ok else 'false'}\n")
            handle.write(f"build_id={data.get('build_id', '')}\n")
            handle.write(f"build_state={data.get('build_state', '')}\n")
    print(f"完成: {manifest_path}")
    if not ok:
        raise SystemExit(1)


if __name__ == "__main__":
    main()
