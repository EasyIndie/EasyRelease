"""Shared App Store Connect API helpers for EasyRelease Python tools.

No project-specific constants: callers pass bundle configs and credentials.
"""

import base64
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
V2_BASE = "https://api.appstoreconnect.apple.com"


def die(message):
    print(f"::error::{message}", file=sys.stderr)
    raise SystemExit(1)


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


def write_key_file(key_id, key_p8):
    """Decode PEM/base64 p8 into a private temp file; caller removes its directory."""
    directory = tempfile.mkdtemp(prefix="easyrelease-asc-")
    path = os.path.join(directory, f"AuthKey_{key_id}.p8")
    if "BEGIN PRIVATE KEY" in key_p8:
        content = key_p8.rstrip("\n") + "\n"
        with open(path, "w", encoding="utf-8") as handle:
            handle.write(content)
    else:
        try:
            data = base64.b64decode(key_p8)
        except Exception as error:
            die(f"asc_key_p8 base64 解码失败: {error}")
        with open(path, "wb") as handle:
            handle.write(data)
    os.chmod(path, 0o600)
    return directory, path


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
        base = V2_BASE if path.startswith("/v2/") else API
        request = urllib.request.Request(
            base + path,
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

    def get_one(self, path, params=None):
        self._refresh()
        base = V2_BASE if path.startswith("/v2/") else API
        url = base + path
        if params:
            url += "?" + urllib.parse.urlencode(params)
        request = urllib.request.Request(
            url, headers={"Authorization": f"Bearer {self.token}"}
        )
        try:
            with urllib.request.urlopen(request, timeout=60) as response:
                return json.loads(response.read())
        except urllib.error.HTTPError as error:
            detail = error.read().decode(errors="replace")
            die(f"GET {path.split('?')[0]} failed: HTTP {error.code}: {detail[:500]}")

    def get_all(self, path, params=None):
        base = V2_BASE if path.startswith("/v2/") else API
        url = base + path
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
