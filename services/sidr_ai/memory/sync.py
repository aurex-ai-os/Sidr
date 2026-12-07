"""Clean-room encrypted cross-device memory/routines sync (`scrypt` + AES-256-GCM)."""

from __future__ import annotations

import base64
import hashlib
import json
import os
import secrets
from pathlib import Path
from typing import Any

from cryptography.hazmat.primitives.ciphers.aead import AESGCM

from ..security.broker import default_data_dir
from .store import MemoryStore

_SYNC_VERSION = 1


def _derive_key(passphrase: str, salt: bytes) -> bytes:
    if not passphrase or len(passphrase) < 4:
        raise ValueError("Sync passphrase must be at least 4 characters")
    return hashlib.scrypt(
        passphrase.encode("utf-8"),
        salt=salt,
        n=2**14,
        r=8,
        p=1,
        dklen=32,
    )


def encrypt_sync_blob(plaintext: bytes, passphrase: str) -> bytes:
    """Encrypt `plaintext` using per-bundle random salt (`scrypt`) and 96-bit nonce AES-256-GCM."""
    salt = secrets.token_bytes(16)
    nonce = secrets.token_bytes(12)
    key = _derive_key(passphrase, salt)
    ct = AESGCM(key).encrypt(nonce, plaintext, b"sidr-sync-v1")
    envelope = {
        "v": _SYNC_VERSION,
        "kdf": "scrypt",
        "salt_b64": base64.b64encode(salt).decode("ascii"),
        "nonce_b64": base64.b64encode(nonce).decode("ascii"),
        "ct_b64": base64.b64encode(ct).decode("ascii"),
    }
    return json.dumps(envelope, separators=(",", ":")).encode("utf-8")


def decrypt_sync_blob(envelope_bytes: bytes, passphrase: str) -> bytes:
    """Verify & decrypt a versioned `encrypt_sync_blob` payload."""
    obj = json.loads(envelope_bytes.decode("utf-8"))
    if not isinstance(obj, dict) or obj.get("v") != _SYNC_VERSION:
        raise ValueError("Unsupported sync bundle version")
    salt = base64.b64decode(str(obj["salt_b64"]))
    nonce = base64.b64decode(str(obj["nonce_b64"]))
    ct = base64.b64decode(str(obj["ct_b64"]))
    key = _derive_key(passphrase, salt)
    return AESGCM(key).decrypt(nonce, ct, b"sidr-sync-v1")


def export_encrypted_sync(
    *,
    sync_dir: Path,
    passphrase: str,
    data_dir: Path | None = None,
    filename: str = "sidr-memory-sync.enc",
) -> dict[str, Any]:
    """Export redacted SQLite memory notes into an encrypted sync file under `sync_dir`."""
    resolved_data = (data_dir or default_data_dir()).expanduser()
    mem = MemoryStore(data_dir=resolved_data)
    records = mem.list_memories(limit=500)
    payload = {
        "schema": 1,
        "memories": [
            {
                "content": r.content,
                "category": r.category,
                "project_scope": r.project_scope,
            }
            for r in records
        ],
    }
    raw = json.dumps(payload, ensure_ascii=False).encode("utf-8")
    enc = encrypt_sync_blob(raw, passphrase)

    sync_dir_exp = sync_dir.expanduser()
    sync_dir_exp.mkdir(parents=True, exist_ok=True)
    out_file = sync_dir_exp / filename
    tmp = sync_dir_exp / f"{filename}.tmp"
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    try:
        os.write(fd, enc)
    finally:
        os.close(fd)
    os.replace(tmp, out_file)
    os.chmod(out_file, 0o600)
    return {
        "ok": True,
        "path": str(out_file),
        "exported_memories": len(records),
        "bytes": len(enc),
    }


def import_encrypted_sync(
    *,
    sync_file: Path,
    passphrase: str,
    data_dir: Path | None = None,
) -> dict[str, Any]:
    """Decrypt `sync_file` and merge non-duplicate redacted notes into `MemoryStore`."""
    resolved_data = (data_dir or default_data_dir()).expanduser()
    dec = decrypt_sync_blob(sync_file.expanduser().read_bytes(), passphrase)
    obj = json.loads(dec.decode("utf-8"))
    items = obj.get("memories") or []
    mem = MemoryStore(data_dir=resolved_data)
    existing = {r.content.strip().lower() for r in mem.list_memories(limit=1000)}
    imported = 0
    for item in items:
        if not isinstance(item, dict):
            continue
        content = str(item.get("content") or "").strip()
        if not content or content.lower() in existing:
            continue
        cat = str(item.get("category") or "fact")
        scope = item.get("project_scope")
        if mem.remember(
            content,
            category=cat,
            project_scope=str(scope) if scope else None,
            reject_secrets=True,
        ):
            existing.add(content.lower())
            imported += 1
    return {"ok": True, "imported_memories": imported, "total_in_bundle": len(items)}
