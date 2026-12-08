# -*- coding: utf-8 -*-
"""
MEDIQ AI - Standalone Ed25519 + SHA-256 Package Verifier
"""

import base64
import hashlib
import json
import sys
from cryptography.hazmat.primitives.asymmetric import ed25519


def verify_mediq_package(pkg_path: str, expected_pub_hex: str) -> bool:
    with open(pkg_path, "r", encoding="utf-8") as f:
        pkg = json.load(f)

    if pkg.get("format") != "MEDIQ_SIGNED_KB_PACKAGE_V1":
        raise ValueError("Invalid package format header.")

    raw_payload = base64.b64decode(pkg["payload_canonical_b64"])
    computed_sha256 = hashlib.sha256(raw_payload).hexdigest()
    if computed_sha256 != pkg["sha256"]:
        raise ValueError("SHA-256 checksum mismatch! Package may be corrupted or tampered.")

    pub_bytes = bytes.fromhex(expected_pub_hex.strip())
    pub_key = ed25519.Ed25519PublicKey.from_public_bytes(pub_bytes)
    sig_bytes = bytes.fromhex(pkg["signature_hex"])
    pub_key.verify(sig_bytes, raw_payload)

    payload = json.loads(raw_payload.decode("utf-8"))
    print(f"[VERIFIED] Package '{pkg_path}' passed SHA-256 + Ed25519 verification.")
    print(f"           Version: {payload['version']} | Records: {len(payload['records'])}")
    return True


if __name__ == "__main__":
    if len(sys.argv) < 3:
        print("Usage: python3 verify_package.py <package.mediqpkg> <public_key.hex>")
        sys.exit(1)
    with open(sys.argv[2], "r", encoding="utf-8") as kf:
        pub_hex = kf.read().strip()
    verify_mediq_package(sys.argv[1], pub_hex)
