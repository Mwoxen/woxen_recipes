#!/usr/bin/env python3
"""Automatic signing via the App Store Connect API – no certificates or profiles to manage by hand.

Each TestFlight run:
  prepare  -> makes sure the bundle ID exists with iCloud (CloudKit) and Push Notifications,
              creates a fresh private key + Apple Distribution certificate, and an App Store
              provisioning profile for it. Writes the files to --out and their IDs to state.json.
  cleanup  -> deletes the profile and revokes the certificate again (builds already uploaded
              to TestFlight/App Store are not affected by revoking a distribution certificate).

Only standard library + the `openssl` binary are used (ES256 JWT signing via openssl).

Environment:
  ASC_KEY_ID, ASC_ISSUER_ID   App Store Connect API key (role Admin)
  ASC_PRIVATE_KEY             contents of AuthKey_<ID>.p8 (raw PEM text or base64 of it)
  OPENSSL                     openssl binary to use (default: openssl)
"""

from __future__ import annotations

import argparse
import base64
import binascii
import json
import os
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request

API = "https://api.appstoreconnect.apple.com/v1"
OPENSSL = os.environ.get("OPENSSL", "openssl")


# ---------------------------------------------------------------- helpers

def fail(message: str) -> None:
    print(f"::error::{message}")
    sys.exit(1)


def b64url(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def private_key_pem() -> str:
    raw = os.environ.get("ASC_PRIVATE_KEY", "").strip()
    if not raw:
        fail("Secret ASC_PRIVATE_KEY mangler (indholdet af AuthKey_XXXX.p8).")
    if "BEGIN PRIVATE KEY" in raw:
        return raw.replace("\r", "") + "\n"
    try:
        decoded = base64.b64decode("".join(raw.split()), validate=True).decode()
    except (binascii.Error, UnicodeDecodeError):
        fail("ASC_PRIVATE_KEY er hverken en .p8-fil eller base64 af en.")
    if "BEGIN PRIVATE KEY" not in decoded:
        fail("ASC_PRIVATE_KEY indeholder ikke en privat nøgle.")
    return decoded.replace("\r", "") + "\n"


def der_ecdsa_to_raw(der: bytes, size: int = 32) -> bytes:
    """Convert an ASN.1 DER ECDSA signature (SEQUENCE{INTEGER r, INTEGER s}) to raw r||s."""
    if len(der) < 8 or der[0] != 0x30:
        raise ValueError("not a DER sequence")
    idx = 2 if der[1] < 0x80 else 2 + (der[1] & 0x7F)
    parts = []
    for _ in range(2):
        if der[idx] != 0x02:
            raise ValueError("expected INTEGER")
        length = der[idx + 1]
        value = der[idx + 2: idx + 2 + length]
        idx += 2 + length
        value = value.lstrip(b"\x00")
        if len(value) > size:
            raise ValueError("integer too large")
        parts.append(value.rjust(size, b"\x00"))
    return parts[0] + parts[1]


def make_jwt(key_id: str, issuer_id: str, key_pem: str) -> str:
    now = int(time.time())
    header = {"alg": "ES256", "kid": key_id, "typ": "JWT"}
    payload = {"iss": issuer_id, "iat": now, "exp": now + 15 * 60, "aud": "appstoreconnect-v1"}
    signing_input = f"{b64url(json.dumps(header).encode())}.{b64url(json.dumps(payload).encode())}"
    with tempfile.NamedTemporaryFile("w", suffix=".p8", delete=False) as fh:
        fh.write(key_pem)
        key_path = fh.name
    try:
        os.chmod(key_path, 0o600)
        der = subprocess.run(
            [OPENSSL, "dgst", "-sha256", "-sign", key_path],
            input=signing_input.encode(), capture_output=True, check=True,
        ).stdout
    except subprocess.CalledProcessError as exc:
        fail(f"Kunne ikke signere med API-nøglen: {exc.stderr.decode(errors='replace').strip()}")
    finally:
        os.remove(key_path)
    return f"{signing_input}.{b64url(der_ecdsa_to_raw(der))}"


class Client:
    def __init__(self) -> None:
        key_id = os.environ.get("ASC_KEY_ID", "").strip()
        issuer_id = os.environ.get("ASC_ISSUER_ID", "").strip()
        if not key_id or not issuer_id:
            fail("Secrets ASC_KEY_ID og ASC_ISSUER_ID skal være sat.")
        self.token = make_jwt(key_id, issuer_id, private_key_pem())

    def call(self, method: str, path: str, body: dict | None = None) -> dict:
        data = json.dumps(body).encode() if body is not None else None
        request = urllib.request.Request(
            API + path, data=data, method=method,
            headers={"Authorization": f"Bearer {self.token}", "Content-Type": "application/json"},
        )
        try:
            with urllib.request.urlopen(request, timeout=60) as response:
                text = response.read().decode()
                return json.loads(text) if text else {}
        except urllib.error.HTTPError as exc:
            detail = exc.read().decode(errors="replace")
            try:
                errors = json.loads(detail).get("errors", [])
                detail = "; ".join(f"{e.get('title')}: {e.get('detail')}" for e in errors) or detail
            except ValueError:
                pass
            raise ApiError(exc.code, f"{method} {path} -> HTTP {exc.code}: {detail}") from None


class ApiError(Exception):
    def __init__(self, status: int, message: str) -> None:
        super().__init__(message)
        self.status = status


# ---------------------------------------------------------------- steps

def ensure_bundle_id(client: Client, identifier: str, name: str) -> str:
    found = client.call("GET", f"/bundleIds?filter[identifier]={identifier}&limit=200")
    for item in found.get("data", []):
        if item["attributes"]["identifier"] == identifier:
            print(f"App ID findes: {identifier}")
            return item["id"]
    created = client.call("POST", "/bundleIds", {"data": {
        "type": "bundleIds",
        "attributes": {"identifier": identifier, "name": name, "platform": "IOS"},
    }})
    print(f"App ID oprettet: {identifier}")
    return created["data"]["id"]


def ensure_capabilities(client: Client, bundle_id: str) -> None:
    existing = client.call("GET", f"/bundleIds/{bundle_id}/bundleIdCapabilities?limit=200")
    have = {item["attributes"]["capabilityType"] for item in existing.get("data", [])}
    wanted = {
        "ICLOUD": [{"key": "ICLOUD_VERSION", "options": [{"key": "XCODE_6"}]}],
        "PUSH_NOTIFICATIONS": None,
    }
    for capability, settings in wanted.items():
        if capability in have:
            print(f"Funktion slået til: {capability}")
            continue
        attributes = {"capabilityType": capability}
        if settings:
            attributes["settings"] = settings
        client.call("POST", "/bundleIdCapabilities", {"data": {
            "type": "bundleIdCapabilities",
            "attributes": attributes,
            "relationships": {"bundleId": {"data": {"type": "bundleIds", "id": bundle_id}}},
        }})
        print(f"Funktion slået til nu: {capability}")


def create_certificate(client: Client, out: str) -> str:
    key_path = os.path.join(out, "distribution.key")
    csr_path = os.path.join(out, "distribution.csr")
    subprocess.run([OPENSSL, "genrsa", "-out", key_path, "2048"], check=True, capture_output=True)
    os.chmod(key_path, 0o600)
    subprocess.run(
        [OPENSSL, "req", "-new", "-key", key_path, "-out", csr_path, "-subj", "/CN=GitHub Actions/C=DK"],
        check=True, capture_output=True,
    )
    with open(csr_path) as fh:
        csr = fh.read()
    try:
        created = client.call("POST", "/certificates", {"data": {
            "type": "certificates",
            "attributes": {"certificateType": "DISTRIBUTION", "csrContent": csr},
        }})
    except ApiError as exc:
        if exc.status == 409:
            fail(
                "Apple tillader ikke flere distributionscertifikater på kontoen. "
                "Tilbagekald et gammelt 'Apple Distribution'-certifikat, der ikke bruges "
                "(fx et efterladt 'GitHub Actions'-certifikat) under Certificates på developer.apple.com, "
                f"og kør igen. ({exc})"
            )
        raise
    data = created["data"]
    with open(os.path.join(out, "distribution.cer"), "wb") as fh:
        fh.write(base64.b64decode(data["attributes"]["certificateContent"]))
    print(f"Certifikat oprettet: {data['id']}")
    return data["id"]


def create_profile(client: Client, bundle_id: str, certificate_id: str, name: str, out: str) -> str:
    created = client.call("POST", "/profiles", {"data": {
        "type": "profiles",
        "attributes": {"name": name, "profileType": "IOS_APP_STORE"},
        "relationships": {
            "bundleId": {"data": {"type": "bundleIds", "id": bundle_id}},
            "certificates": {"data": [{"type": "certificates", "id": certificate_id}]},
        },
    }})
    data = created["data"]
    with open(os.path.join(out, "profile.mobileprovision"), "wb") as fh:
        fh.write(base64.b64decode(data["attributes"]["profileContent"]))
    print(f"Profil oprettet: {name} ({data['id']})")
    return data["id"]


def cmd_prepare(args: argparse.Namespace) -> None:
    os.makedirs(args.out, exist_ok=True)
    client = Client()
    state_path = os.path.join(args.out, "state.json")
    state: dict = {}
    try:
        bundle_id = ensure_bundle_id(client, args.bundle_id, args.app_name)
        ensure_capabilities(client, bundle_id)
        state["certificate_id"] = create_certificate(client, args.out)
        state["profile_id"] = create_profile(client, bundle_id, state["certificate_id"], args.profile_name, args.out)
    except ApiError as exc:
        if exc.status in (401, 403):
            fail(f"App Store Connect afviste API-nøglen. Nøglen skal have rollen Admin. ({exc})")
        fail(str(exc))
    finally:
        with open(state_path, "w") as fh:
            json.dump(state, fh)


def cmd_cleanup(args: argparse.Namespace) -> None:
    state_path = os.path.join(args.out, "state.json")
    if not os.path.exists(state_path):
        print("Intet at rydde op.")
        return
    with open(state_path) as fh:
        state = json.load(fh)
    if not state:
        print("Intet at rydde op.")
        return
    client = Client()
    for kind, key in (("profiles", "profile_id"), ("certificates", "certificate_id")):
        if key in state:
            try:
                client.call("DELETE", f"/{kind}/{state[key]}")
                print(f"Slettet: {kind}/{state[key]}")
            except ApiError as exc:
                print(f"::warning::Kunne ikke slette {kind}/{state[key]}: {exc}")


def main() -> None:
    parser = argparse.ArgumentParser()
    sub = parser.add_subparsers(dest="command", required=True)
    prepare = sub.add_parser("prepare")
    prepare.add_argument("--bundle-id", required=True)
    prepare.add_argument("--app-name", required=True)
    prepare.add_argument("--profile-name", required=True)
    prepare.add_argument("--out", required=True)
    cleanup = sub.add_parser("cleanup")
    cleanup.add_argument("--out", required=True)
    args = parser.parse_args()
    {"prepare": cmd_prepare, "cleanup": cmd_cleanup}[args.command](args)


if __name__ == "__main__":
    main()
