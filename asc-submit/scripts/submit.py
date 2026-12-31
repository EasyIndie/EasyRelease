#!/usr/bin/env python3
"""Submit an App Store Connect version for review (explicit, gated action)."""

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


def find_build(client, app_id, version, build_number):
    candidates = client.get_all(f"/apps/{app_id}/builds", {"limit": 100})
    for build in candidates:
        attrs = build.get("attributes", {})
        if attrs.get("version", "") != build_number:
            continue
        try:
            pre = client.call("GET", f"/builds/{build['id']}/preReleaseVersion")
        except SystemExit:
            continue
        pre_attrs = (pre.get("data") or {}).get("attributes", {})
        if pre_attrs.get("version", "") != version:
            continue
        if pre_attrs.get("platform", "") != platform:
            continue
        return build
    return None


def write_outputs(values):
    output = os.environ.get("GITHUB_OUTPUT")
    if output:
        with open(output, "a", encoding="utf-8") as handle:
            for key, value in values.items():
                handle.write(f"{key}={value}\n")


bundle_id = os.environ.get("EASYRELEASE_BUNDLE_ID", "").strip()
version_string = os.environ.get("EASYRELEASE_VERSION", "").strip()
build_number = os.environ.get("EASYRELEASE_BUILD_NUMBER", "").strip()
platform = os.environ.get("EASYRELEASE_PLATFORM", "MAC_OS").strip() or "MAC_OS"
dry_run = is_true(os.environ.get("EASYRELEASE_DRY_RUN", "false"))
key_id = os.environ.get("EASYRELEASE_ASC_KEY_ID", "")
issuer = os.environ.get("EASYRELEASE_ASC_ISSUER_ID", "")
key_p8 = os.environ.get("EASYRELEASE_ASC_KEY_P8", "")
workspace = os.environ.get("GITHUB_WORKSPACE", os.getcwd())
out_dir = os.environ.get("EASYRELEASE_OUTPUT_DIR", "") or os.path.join(
    workspace, "easyrelease"
)

if not bundle_id or not version_string:
    die("bundle_id 和 version 不能为空")
if platform not in {"MAC_OS", "IOS"}:
    die("platform 只能是 MAC_OS 或 IOS")
if not key_id or not issuer or not key_p8:
    die("需要 asc_key_id / asc_issuer_id / asc_key_p8")

key_dir, key_path = write_key_file(key_id, key_p8)
submitted = False
submission_id = ""
version_id = ""
build_id = ""
actions = []
try:
    client = Client(issuer, key_id, key_path)
    app = app_for_bundle(client, bundle_id)
    app_id = app["id"]
    versions = client.get_all(f"/apps/{app_id}/appStoreVersions", {"limit": 200})
    matches = [
        item
        for item in versions
        if item.get("attributes", {}).get("platform") == platform
        and item.get("attributes", {}).get("versionString") == version_string
    ]
    if not matches:
        die(f"ASC 中找不到 {platform} {version_string} 版本草稿")
    target = matches[0]
    version_id = target["id"]
    state = target.get("attributes", {}).get("appStoreState", "")
    actions.append({"step": "version", "id": version_id, "state": state})

    detail = client.get_one(f"/appStoreVersions/{version_id}", {"include": "build"})
    included = detail.get("included", [])
    attached_build = next(
        (item for item in included if item.get("type") == "builds"), None
    )
    if attached_build:
        build_id = attached_build["id"]

    existing = []
    try:
        existing = client.get_all(
            f"/apps/{app_id}/reviewSubmissions",
            {"limit": 50, "filter[platform]": platform},
        )
    except SystemExit:
        existing = []
    active = next(
        (
            item
            for item in existing
            if item.get("attributes", {}).get("state")
            in {"WAITING_FOR_REVIEW", "IN_REVIEW"}
        ),
        None,
    )
    if active:
        submission_id = active["id"]
        actions.append(
            {"step": "already-active", "submission_id": submission_id}
        )
        if not dry_run:
            die(f"已存在审核中的 submission {submission_id}，不重复提交")
    elif state in {"WAITING_FOR_REVIEW", "IN_REVIEW"}:
        actions.append({"step": "already-submitted", "state": state})
        if not dry_run:
            die(f"版本状态已是 {state}，不重复提交")
    else:
        if build_number:
            build = find_build(client, app_id, version_string, build_number)
            if not build:
                die(
                    f"找不到 {version_string} ({build_number}) 的 VALID build；"
                    "请等待 App Store Connect 处理完成"
                )
            build_state = build.get("attributes", {}).get("processingState", "")
            if build_state != "VALID":
                die(f"build {build_number} 当前状态为 {build_state}，尚未 VALID")
            build_id = build["id"]
            if not attached_build or attached_build["id"] != build_id:
                actions.append({"step": "attach-build", "build_id": build_id})
                if not dry_run:
                    client.call(
                        "PATCH",
                        f"/appStoreVersions/{version_id}",
                        {
                            "data": {
                                "type": "appStoreVersions",
                                "id": version_id,
                                "relationships": {
                                    "build": {
                                        "data": {"type": "builds", "id": build_id}
                                    }
                                },
                            }
                        },
                    )
        if not build_id:
            die("版本还没有关联 build；请传 build_number 并等待构建处理完成")
        actions.append({"step": "create-review-submission"})
        if not dry_run:
            created = client.call(
                "POST",
                "/reviewSubmissions",
                {
                    "data": {
                        "type": "reviewSubmissions",
                        "attributes": {"platform": platform},
                        "relationships": {
                            "app": {"data": {"type": "apps", "id": app_id}}
                        },
                    }
                },
            )
            submission_id = created["data"]["id"]
            client.call(
                "POST",
                "/reviewSubmissionItems",
                {
                    "data": {
                        "type": "reviewSubmissionItems",
                        "relationships": {
                            "reviewSubmission": {
                                "data": {
                                    "type": "reviewSubmissions",
                                    "id": submission_id,
                                }
                            },
                            "appStoreVersion": {
                                "data": {
                                    "type": "appStoreVersions",
                                    "id": version_id,
                                }
                            },
                        },
                    }
                },
            )
            client.call(
                "PATCH",
                f"/reviewSubmissions/{submission_id}",
                {
                    "data": {
                        "type": "reviewSubmissions",
                        "id": submission_id,
                        "attributes": {"submitted": True},
                    }
                },
            )
            submitted = True
finally:
    shutil.rmtree(key_dir, ignore_errors=True)

os.makedirs(out_dir, exist_ok=True)
manifest_path = os.path.join(out_dir, "asc-submit-manifest.json")
manifest = {
    "schema": 1,
    "platform": "apple",
    "type": "asc-submit",
    "status": "dry-run" if dry_run else ("submitted" if submitted else "ok"),
    "bundle_id": bundle_id,
    "version": version_string,
    "build_number": build_number,
    "platform_name": platform,
    "dry_run": dry_run,
    "submitted": submitted,
    "submission_id": submission_id,
    "version_id": version_id,
    "build_id": build_id,
    "actions": actions,
}
with open(manifest_path, "w", encoding="utf-8") as handle:
    json.dump(manifest, handle, ensure_ascii=False, indent=2, sort_keys=True)
    handle.write("\n")
write_outputs(
    {
        "submitted": "true" if submitted else "false",
        "submission_id": submission_id,
        "version_id": version_id,
        "build_id": build_id,
        "manifest_path": manifest_path,
    }
)
print(f"完成: {manifest_path}")
