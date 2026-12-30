#!/usr/bin/env python3
import json
import os
import sys
sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "..", "lib"))
from asc_client import Client, die, write_key_file

def is_true(v):
    return str(v or "").strip().lower() in {"1","true","yes","on"}

bundle_id = os.environ.get("EASYRELEASE_BUNDLE_ID", "").strip()
version = os.environ.get("EASYRELEASE_VERSION", "").strip()
platforms = [x.strip() for x in os.environ.get("EASYRELEASE_PLATFORMS", "IOS,MAC_OS").split(",") if x.strip()]
create_missing = is_true(os.environ.get("EASYRELEASE_CREATE_MISSING", "false"))
dry_run = is_true(os.environ.get("EASYRELEASE_DRY_RUN", "false"))
key_id = os.environ.get("EASYRELEASE_ASC_KEY_ID", "")
issuer = os.environ.get("EASYRELEASE_ASC_ISSUER_ID", "")
key_p8 = os.environ.get("EASYRELEASE_ASC_KEY_P8", "")
workspace = os.environ.get("GITHUB_WORKSPACE", os.getcwd())
out_dir = os.environ.get("EASYRELEASE_OUTPUT_DIR", "") or os.path.join(workspace, "easyrelease")

if not bundle_id or not version:
    die("bundle_id 和 version 不能为空")
key_dir, key_path = write_key_file(key_id, key_p8)
try:
    client = Client(issuer, key_id, key_path)
    apps = client.get_all("/apps", {"limit": 200})
    app = next((a for a in apps if a.get("attributes", {}).get("bundleId") == bundle_id), None)
    if not app:
        die(f"ASC 中找不到 bundleId={bundle_id} 的 App")
    app_id = app["id"]
    versions = client.get_all(f"/apps/{app_id}/appStoreVersions", {"limit": 200})
    changed = False
    rows = []
    for platform in platforms:
        candidates = [v for v in versions if v.get("attributes", {}).get("platform") == platform]
        draft = next((v for v in candidates if v.get("attributes", {}).get("appStoreState") == "PREPARE_FOR_SUBMISSION"), None)
        if draft:
            current = draft.get("attributes", {}).get("versionString", "")
            row = {"platform": platform, "id": draft["id"], "version_before": current, "action": "none"}
            if current != version:
                if dry_run:
                    row["action"] = "would_update"
                else:
                    client.call("PATCH", f"/appStoreVersions/{draft['id']}", {
                        "data": {"type": "appStoreVersions", "id": draft["id"],
                                 "attributes": {"versionString": version}}
                    })
                    changed = True
                    row["action"] = "updated"
            rows.append(row)
        elif create_missing:
            if dry_run:
                rows.append({"platform": platform, "action": "would_create"})
            else:
                created = client.call("POST", "/appStoreVersions", {
                    "data": {"type": "appStoreVersions",
                             "attributes": {"platform": platform, "versionString": version},
                             "relationships": {"app": {"data": {"type": "apps", "id": app_id}}}}
                })
                changed = True
                rows.append({"platform": platform, "id": created["data"]["id"], "action": "created"})
        else:
            rows.append({"platform": platform, "action": "no_draft"})
        print(f"ASC {platform}: {rows[-1]}")
    os.makedirs(out_dir, exist_ok=True)
    manifest_path = os.path.join(out_dir, "asc-versions-manifest.json")
    manifest = {
        "schema": 1, "platform": "apple", "type": "asc-versions", "status": "ok",
        "bundle_id": bundle_id, "version": version, "dry_run": dry_run,
        "changed": changed, "versions": rows,
    }
    with open(manifest_path, "w", encoding="utf-8") as f:
        json.dump(manifest, f, ensure_ascii=False, indent=2)
        f.write("\n")
    out = os.environ.get("GITHUB_OUTPUT")
    if out:
        with open(out, "a", encoding="utf-8") as f:
            f.write(f"manifest_path={manifest_path}\n")
            f.write(f"changed={'true' if changed else 'false'}\n")
finally:
    import shutil
    shutil.rmtree(key_dir, ignore_errors=True)
