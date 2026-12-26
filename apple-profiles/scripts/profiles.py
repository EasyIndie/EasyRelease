#!/usr/bin/env python3
"""Config-driven Apple Developer Bundle ID / capability / provisioning profile manager.

Generic EasyRelease tool: reads bundle definitions from a project JSON config,
reuses or creates bundle IDs/profiles, and writes profile files + manifest.
No project identifiers are hardcoded.
"""

import base64
import hashlib
import json
import os
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request

API = "https://api.appstoreconnect.apple.com/v1"

DISTRIBUTIONS = {
    "developer-id": {
        "profile_type": "MAC_APP_DIRECT",
        "label": "Developer ID",
        "extension": ".provisionprofile",
    },
    "appstore": {
        "profile_type": "MAC_APP_STORE",
        "label": "App Store",
        "extension": ".provisionprofile",
    },
    "ios": {
        "profile_type": "IOS_APP_STORE",
        "label": "iOS App Store",
        "extension": ".mobileprovision",
    },
}


def die(message):
    print(f"::error::{message}", file=sys.stderr)
    raise SystemExit(1)


def is_true(value):
    return str(value or "").strip().lower() in {"1", "true", "yes", "on"}


def b64url(data):
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def asc_token(issuer, key_id, key_path):
    header = b64url(json.dumps({"alg": "ES256", "kid": key_id, "typ": "JWT"}).encode())
    now = int(time.time())
    payload = b64url(
        json.dumps(
            {"iss": issuer, "iat": now, "exp": now + 1200, "aud": "appstoreconnect-v1"}
        ).encode()
    )
    message = f"{header}.{payload}".encode()
    result = subprocess.run(
        ["openssl", "dgst", "-sha256", "-sign", key_path],
        input=message,
        capture_output=True,
    )
    if result.returncode != 0:
        die("无法用 openssl 签署 App Store Connect JWT")
    der = result.stdout
    pos = 2
    parts = []
    for _ in range(2):
        length = der[pos + 1]
        value = der[pos + 2 : pos + 2 + length]
        parts.append(value.lstrip(b"\0").rjust(32, b"\0"))
        pos += 2 + length
    return f"{header}.{payload}.{b64url(parts[0] + parts[1])}"


class Client:
    def __init__(self, issuer, key_id, key_path):
        self.issuer = issuer
        self.key_id = key_id
        self.key_path = key_path
        self.token = asc_token(issuer, key_id, key_path)
        self.created = time.time()

    def _refresh(self):
        if time.time() - self.created > 900:
            self.token = asc_token(self.issuer, self.key_id, self.key_path)
            self.created = time.time()

    def call(self, method, path, body=None):
        self._refresh()
        request = urllib.request.Request(
            API + path,
            method=method,
            data=json.dumps(body).encode() if body is not None else None,
            headers={
                "Authorization": f"Bearer {self.token}",
                "Content-Type": "application/json",
            },
        )
        try:
            with urllib.request.urlopen(request, timeout=60) as response:
                raw = response.read()
                return json.loads(raw) if raw else {}
        except urllib.error.HTTPError as error:
            detail = error.read().decode(errors="replace")
            die(f"{method} {path.split('?')[0]} failed: HTTP {error.code}: {detail[:500]}")

    def get_all(self, path, params=None):
        url = API + path
        if params:
            url += "?" + urllib.parse.urlencode(params)
        items = []
        while url:
            self._refresh()
            request = urllib.request.Request(
                url, headers={"Authorization": f"Bearer {self.token}"}
            )
            try:
                with urllib.request.urlopen(request, timeout=60) as response:
                    payload = json.loads(response.read())
            except urllib.error.HTTPError as error:
                detail = error.read().decode(errors="replace")
                die(f"GET {path} failed: HTTP {error.code}: {detail[:500]}")
            items.extend(payload.get("data", []))
            url = payload.get("links", {}).get("next")
        return items


def load_config(path):
    try:
        with open(path, encoding="utf-8") as handle:
            config = json.load(handle)
    except Exception as error:
        die(f"无法读取配置 {path}: {error}")
    bundles = config.get("bundles")
    if not isinstance(bundles, list) or not bundles:
        die("配置需要非空 bundles 数组")
    seen_ids = set()
    seen_files = set()
    normalized = []
    for index, raw in enumerate(bundles):
        if not isinstance(raw, dict):
            die(f"bundles[{index}] 必须是对象")
        identifier = str(raw.get("identifier", "")).strip()
        name = str(raw.get("name", "")).strip()
        if not identifier or not name:
            die(f"bundles[{index}] 需要 identifier 和 name")
        if not all(part and part.replace("-", "").isalnum() for part in identifier.split(".")):
            die(f"非法 bundle identifier: {identifier}")
        if identifier in seen_ids:
            die(f"重复 bundle identifier: {identifier}")
        seen_ids.add(identifier)
        capabilities = raw.get("capabilities", [])
        if not isinstance(capabilities, list) or not all(
            isinstance(item, str) and item for item in capabilities
        ):
            die(f"{identifier}: capabilities 必须是字符串数组")
        for key in ("profile_names", "file_names"):
            mapping = raw.get(key, {})
            if not isinstance(mapping, dict):
                die(f"{identifier}: {key} 必须是对象")
        normalized.append(
            {
                "identifier": identifier,
                "name": name,
                "capabilities": capabilities,
                "profile_names": raw.get("profile_names", {}),
                "file_names": raw.get("file_names", {}),
            }
        )
    return normalized


def select_distributions(value):
    value = (value or "all").strip()
    if value == "all":
        return list(DISTRIBUTIONS)
    selected = [item.strip() for item in value.split(",") if item.strip()]
    if not selected:
        die("distribution 不能为空")
    for item in selected:
        if item not in DISTRIBUTIONS:
            die(f"未知 distribution: {item}")
    return list(dict.fromkeys(selected))


def profile_spec(bundle, distribution):
    dist = DISTRIBUTIONS[distribution]
    profile_name = bundle["profile_names"].get(
        distribution, f"{bundle['name']} {dist['label']}"
    )
    file_name = bundle["file_names"].get(
        distribution, f"{bundle['identifier']}-{distribution}{dist['extension']}"
    )
    if "/" in file_name or "\\" in file_name or file_name in {".", ".."}:
        die(f"{bundle['identifier']}: 非法 file_names: {file_name}")
    return {
        "profile_name": profile_name,
        "file_name": file_name,
        "profile_type": dist["profile_type"],
    }


def write_outputs(manifest_path, count):
    output = os.environ.get("GITHUB_OUTPUT")
    if output:
        with open(output, "a", encoding="utf-8") as handle:
            handle.write(f"manifest_path={manifest_path}\n")
            handle.write(f"count={count}\n")


def main():
    config_path = os.environ.get("EASYRELEASE_PROFILES_CONFIG", "")
    if not config_path:
        die("config 不能为空")
    bundles = load_config(config_path)
    distributions = select_distributions(
        os.environ.get("EASYRELEASE_PROFILES_DISTRIBUTION", "all")
    )
    sign_sha1 = os.environ.get("EASYRELEASE_SIGN_SHA1", "").upper()
    dry_run = is_true(os.environ.get("EASYRELEASE_DRY_RUN", "false"))
    debug = is_true(os.environ.get("EASYRELEASE_DEBUG", "false"))
    workspace = os.environ.get("GITHUB_WORKSPACE", os.getcwd())
    out = os.environ.get("EASYRELEASE_PROFILES_OUT", "") or os.path.join(workspace, "profiles")
    os.makedirs(out, exist_ok=True)
    os.chmod(out, 0o700)

    plans = []
    seen_files = set()
    for bundle in bundles:
        for distribution in distributions:
            spec = profile_spec(bundle, distribution)
            if spec["file_name"] in seen_files:
                die(f"输出文件名重复: {spec['file_name']}")
            seen_files.add(spec["file_name"])
            plans.append((bundle, distribution, spec))

    print("::group::EasyRelease Apple Profiles")
    print(f"  config       : {config_path}")
    print(f"  distributions: {','.join(distributions)}")
    print(f"  bundles      : {len(bundles)}")
    print(f"  profiles     : {len(plans)}")
    print(f"  out          : {out}")
    print(f"  dry_run      : {'true' if dry_run else 'false'}")
    if debug:
        print(f"  runner os    : {os.uname().sysname} {os.uname().release}")
    print("::endgroup::")

    entries = []
    if not dry_run:
        if not sign_sha1:
            die("sign_sha1 不能为空")
        key_id = os.environ.get("EASYRELEASE_ASC_KEY_ID", "")
        issuer = os.environ.get("EASYRELEASE_ASC_ISSUER_ID", "")
        key_p8 = os.environ.get("EASYRELEASE_ASC_KEY_P8", "")
        if not key_id or not issuer or not key_p8:
            die("需要 asc_key_id / asc_issuer_id / asc_key_p8")
        with tempfile.TemporaryDirectory(prefix="easyrelease-profiles-") as tmp:
            key_path = os.path.join(tmp, f"AuthKey_{key_id}.p8")
            if "BEGIN PRIVATE KEY" in key_p8:
                content = key_p8.rstrip("\n") + "\n"
                with open(key_path, "w", encoding="utf-8") as handle:
                    handle.write(content)
            else:
                try:
                    data = base64.b64decode(key_p8)
                except Exception as error:
                    die(f"asc_key_p8 base64 解码失败: {error}")
                with open(key_path, "wb") as handle:
                    handle.write(data)
            os.chmod(key_path, 0o600)
            client = Client(issuer, key_id, key_path)
            cert_id = None
            for item in client.get_all("/certificates", {"limit": 200}):
                try:
                    der = base64.b64decode(item["attributes"]["certificateContent"])
                except Exception:
                    continue
                if hashlib.sha1(der).hexdigest().upper() == sign_sha1:
                    cert_id = item["id"]
                    print(f"signing certificate: {cert_id} {item['attributes'].get('name', '')}")
                    break
            if not cert_id:
                die(f"没有 App Store Connect 证书匹配 SIGN_SHA1={sign_sha1}")
            entries = sync(client, out, plans, cert_id)
    else:
        for bundle, distribution, spec in plans:
            entries.append(
                {
                    "identifier": bundle["identifier"],
                    "distribution": distribution,
                    "profile_name": spec["profile_name"],
                    "profile_type": spec["profile_type"],
                    "file": os.path.join(out, spec["file_name"]),
                    "status": "planned",
                }
            )

    manifest_path = os.path.join(out, "apple-profiles-manifest.json")
    manifest = {
        "schema": 1,
        "platform": "apple",
        "type": "profiles",
        "status": "dry-run" if dry_run else "ok",
        "dry_run": dry_run,
        "count": len(entries),
        "profiles": entries,
    }
    with open(manifest_path, "w", encoding="utf-8") as handle:
        json.dump(manifest, handle, indent=2, sort_keys=True)
        handle.write("\n")
    os.chmod(manifest_path, 0o600)
    write_outputs(manifest_path, len(entries))
    print(f"完成: {manifest_path}")


def sync(client, out, plans, cert_id):
    entries = []
    bundle_cache = {}
    for bundle, distribution, spec in plans:
        identifier = bundle["identifier"]
        if identifier not in bundle_cache:
            found = client.get_all(
                "/bundleIds",
                {"limit": 200, "filter[identifier]": identifier},
            )
            found = [
                item
                for item in found
                if item.get("attributes", {}).get("identifier") == identifier
            ]
            if found:
                bundle_id = found[0]["id"]
                print(f"{identifier}: existing bundle id {bundle_id}")
            else:
                created = client.call(
                    "POST",
                    "/bundleIds",
                    {
                        "data": {
                            "type": "bundleIds",
                            "attributes": {
                                "identifier": identifier,
                                "name": bundle["name"],
                                "platform": "UNIVERSAL",
                            },
                        }
                    },
                )
                bundle_id = created["data"]["id"]
                print(f"{identifier}: created bundle id {bundle_id}")
            bundle_cache[identifier] = bundle_id
            existing_caps = {
                item["attributes"]["capabilityType"]
                for item in client.get_all(f"/bundleIds/{bundle_id}/bundleIdCapabilities")
            }
            for capability in bundle["capabilities"]:
                if capability in existing_caps:
                    print(f"  capability {capability}: already enabled")
                    continue
                client.call(
                    "POST",
                    "/bundleIdCapabilities",
                    {
                        "data": {
                            "type": "bundleIdCapabilities",
                            "attributes": {"capabilityType": capability},
                            "relationships": {
                                "bundleId": {"data": {"type": "bundleIds", "id": bundle_id}}
                            },
                        }
                    },
                )
                print(f"  capability {capability}: enabled")
        bundle_id = bundle_cache[identifier]

        profile = None
        for item in client.get_all(f"/bundleIds/{bundle_id}/profiles"):
            attrs = item.get("attributes", {})
            if (
                attrs.get("name") == spec["profile_name"]
                and attrs.get("profileState") == "ACTIVE"
                and attrs.get("profileType") == spec["profile_type"]
            ):
                profile = item
                break
        status = "reused"
        if profile:
            certs = client.get_all(f"/profiles/{profile['id']}/certificates")
            if cert_id not in [item["id"] for item in certs]:
                die(
                    f"profile {profile['id']} ({spec['profile_name']}) 存在但未包含目标签名证书;"
                    "请先在 App Store Connect 删除旧 profile 后重跑"
                )
            profile = client.call("GET", f"/profiles/{profile['id']}")["data"]
            print(f"  profile {profile['id']} ({spec['profile_name']}): reused")
        else:
            created = client.call(
                "POST",
                "/profiles",
                {
                    "data": {
                        "type": "profiles",
                        "attributes": {
                            "name": spec["profile_name"],
                            "profileType": spec["profile_type"],
                        },
                        "relationships": {
                            "bundleId": {"data": {"type": "bundleIds", "id": bundle_id}},
                            "certificates": {
                                "data": [{"type": "certificates", "id": cert_id}]
                            },
                        },
                    }
                },
            )
            profile = created["data"]
            status = "created"
            print(f"  profile {profile['id']} ({spec['profile_name']}): created")
        content_b64 = profile.get("attributes", {}).get("profileContent")
        if not content_b64:
            die(f"profile {profile.get('id')} 没有 profileContent")
        content = base64.b64decode(content_b64)
        path = os.path.join(out, spec["file_name"])
        with open(path, "wb") as handle:
            handle.write(content)
        os.chmod(path, 0o600)
        print(f"  wrote {path}")
        entries.append(
            {
                "identifier": identifier,
                "distribution": distribution,
                "profile_id": profile.get("id", ""),
                "profile_name": spec["profile_name"],
                "profile_type": spec["profile_type"],
                "file": path,
                "status": status,
            }
        )
    return entries


if __name__ == "__main__":
    main()
