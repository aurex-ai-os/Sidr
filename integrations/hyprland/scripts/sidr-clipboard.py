#!/usr/bin/env python3
"""Opt-in Wayland clipboard history store (~/.local/share/sidr/clipboard.json, 200 items max)."""

from __future__ import annotations

import argparse
import base64
import hashlib
import json
import os
import subprocess
import sys
import time
import urllib.parse
from pathlib import Path
from typing import Any

DATA_DIR = Path(os.environ.get("XDG_DATA_HOME") or (Path.home() / ".local/share")) / "sidr"
STORE_PATH = DATA_DIR / "clipboard.json"
CACHE_ROOT = Path(os.environ.get("XDG_CACHE_HOME") or (Path.home() / ".cache")) / "sidr"
THUMB_DIR = CACHE_ROOT / "clip-thumbs"
CONFIG_PATH = Path.home() / ".config" / "ai-native-shell" / "config.json"
LEGACY_CLIP_SCRIPT = Path.home() / ".config" / "hypr" / "scripts" / "clip-media-index.py"
MAX_ITEMS = 200
MAX_TEXT_BYTES = 65536
MAX_IMAGE_BYTES = 12 * 1024 * 1024


def clipboard_tracking_enabled() -> bool:
    if not CONFIG_PATH.is_file():
        return True
    try:
        data = json.loads(CONFIG_PATH.read_text(encoding="utf-8"))
        spot = data.get("spotlight") or {}
        if isinstance(spot, dict) and isinstance(spot.get("clipboard_history_enabled"), bool):
            return bool(spot["clipboard_history_enabled"])
    except Exception:
        pass
    return True


def load_store() -> list[dict[str, Any]]:
    if not STORE_PATH.is_file():
        return []
    try:
        arr = json.loads(STORE_PATH.read_text(encoding="utf-8"))
        return arr if isinstance(arr, list) else []
    except Exception:
        return []


def save_store(items: list[dict[str, Any]]) -> None:
    DATA_DIR.mkdir(parents=True, exist_ok=True)
    trimmed = items[:MAX_ITEMS]
    tmp = STORE_PATH.with_suffix(".json.tmp")
    tmp.write_text(json.dumps(trimmed, ensure_ascii=False, indent=2), encoding="utf-8")
    os.replace(tmp, STORE_PATH)

    keep_thumbs = {it.get("thumbPath") for it in trimmed if it.get("thumbPath")}
    if THUMB_DIR.is_dir():
        for f in THUMB_DIR.iterdir():
            if f.name.startswith("sidr_") and str(f) not in keep_thumbs:
                try:
                    f.unlink()
                except OSError:
                    pass


def record_clipboard() -> int:
    if not clipboard_tracking_enabled():
        return 0

    try:
        mime_res = subprocess.run(["wl-paste", "--list-types"], capture_output=True, text=True, timeout=1.5)
    except Exception:
        return 0

    if mime_res.returncode != 0:
        return 0

    mimes = [m.strip() for m in mime_res.stdout.splitlines() if m.strip()]
    mimes_lower = {m.lower() for m in mimes}

    # Honor password managers' Wayland sensitivity hint strictly
    if "x-kde-passwordmanagerhint" in mimes_lower:
        return 0

    now = int(time.time())
    items = load_store()

    # Check image first if no text/plain is preferred (or explicit screenshot)
    img_mime = next((m for m in mimes if m.lower().startswith("image/")), None)
    text_mime = next((m for m in mimes if m.lower().startswith("text/plain")), None)

    new_item: dict[str, Any] | None = None
    if img_mime and "text/uri-list" not in mimes_lower and not text_mime:
        try:
            raw = subprocess.run(["wl-paste", "--type", img_mime], capture_output=True, timeout=3).stdout
        except Exception:
            return 0
        if not raw or len(raw) > MAX_IMAGE_BYTES:
            return 0
        digest = hashlib.sha256(raw).hexdigest()[:16]
        ext = img_mime.split("/", 1)[-1].split(";")[0].lower()
        if ext == "jpeg":
            ext = "jpg"
        if ext not in ("png", "jpg", "webp", "gif", "bmp"):
            ext = "png"
        THUMB_DIR.mkdir(parents=True, exist_ok=True)
        thumb = THUMB_DIR / f"sidr_{digest}.{ext}"
        if not thumb.is_file():
            thumb.write_bytes(raw)
        size_kb = max(1, len(raw) // 1024)
        new_item = {
            "id": digest,
            "kind": "image",
            "mimeType": img_mime,
            "preview": f"Image · {ext.upper()} ({size_kb} KB)",
            "meta": f"{ext.upper()} · {size_kb} KB",
            "thumbPath": str(thumb),
            "text": "",
            "timestamp": now,
            "searchText": f"image {ext} {size_kb}kb",
        }
    elif text_mime or mimes:
        try:
            raw_txt = subprocess.run(["wl-paste", "--no-newline"], capture_output=True, timeout=2).stdout
        except Exception:
            return 0
        if not raw_txt:
            return 0
        txt = raw_txt[:MAX_TEXT_BYTES].decode("utf-8", errors="replace")
        if not txt.strip():
            return 0
        digest = hashlib.sha256(txt.encode("utf-8")).hexdigest()[:16]
        single_line = " ".join(txt.splitlines()).strip()
        preview = single_line[:140] + ("..." if len(single_line) > 140 else "")
        new_item = {
            "id": digest,
            "kind": "text",
            "mimeType": "text/plain",
            "preview": preview,
            "meta": f"{len(txt)} chars",
            "thumbPath": "",
            "text": txt,
            "timestamp": now,
            "searchText": txt[:1024].lower(),
        }

    if not new_item:
        return 0

    items = [it for it in items if it.get("id") != new_item["id"]]
    items.insert(0, new_item)
    save_store(items)
    return 0


def list_items() -> int:
    items = load_store()
    # Merge any existing cliphist media items cleanly when present so video/older items stay visible
    seen_texts = {it.get("preview", "") for it in items}
    if LEGACY_CLIP_SCRIPT.is_file():
        try:
            res = subprocess.run(["python3", str(LEGACY_CLIP_SCRIPT)], capture_output=True, text=True, timeout=3)
            if res.returncode == 0 and res.stdout.strip():
                legacy = json.loads(res.stdout)
                if isinstance(legacy, list):
                    for leg in legacy:
                        pv = leg.get("preview", "")
                        if pv and pv not in seen_texts:
                            leg.setdefault("source", "cliphist")
                            items.append(leg)
                            seen_texts.add(pv)
        except Exception:
            pass
    print(json.dumps(items[:MAX_ITEMS], ensure_ascii=False))
    return 0


def copy_item(item_id: str) -> int:
    for it in load_store():
        if it.get("id") == item_id:
            if it.get("kind") == "image" and it.get("thumbPath") and Path(it["thumbPath"]).is_file():
                with open(it["thumbPath"], "rb") as f:
                    subprocess.run(["wl-copy", "--type", it.get("mimeType") or "image/png"], stdin=f, timeout=2)
                return 0
            txt = it.get("text") or it.get("preview") or ""
            subprocess.run(["wl-copy"], input=txt.encode("utf-8"), timeout=2)
            return 0
    return 1


def transform_clipboard(op: str) -> int:
    try:
        raw = subprocess.run(["wl-paste", "--no-newline"], capture_output=True, timeout=2).stdout
        txt = raw.decode("utf-8", errors="replace")
    except Exception:
        print(json.dumps({"ok": False, "error": "Clipboard empty or unavailable"}))
        return 0

    if not txt:
        print(json.dumps({"ok": False, "error": "Clipboard is empty"}))
        return 0

    out = txt
    label = op
    if op == "upper":
        out = txt.upper()
        label = "UPPERCASE"
    elif op == "lower":
        out = txt.lower()
        label = "lowercase"
    elif op == "title":
        out = txt.title()
        label = "Title Case"
    elif op == "b64enc":
        out = base64.b64encode(txt.encode("utf-8")).decode("ascii")
        label = "Base64 Encoded"
    elif op == "b64dec":
        try:
            out = base64.b64decode(txt.strip(), validate=False).decode("utf-8", errors="replace")
            label = "Base64 Decoded"
        except Exception as exc:
            print(json.dumps({"ok": False, "error": f"Invalid Base64: {exc}"}))
            return 0
    elif op == "urlenc":
        out = urllib.parse.quote(txt, safe="")
        label = "URL Encoded"
    elif op == "urldec":
        out = urllib.parse.unquote(txt)
        label = "URL Decoded"
    elif op == "wc":
        words = len(txt.split())
        lines = len(txt.splitlines())
        out = f"{words} words · {len(txt)} chars · {lines} lines"
        label = "Word Count"
        print(json.dumps({"ok": True, "label": label, "output": out}))
        return 0

    subprocess.run(["wl-copy"], input=out.encode("utf-8"), timeout=2)
    print(json.dumps({"ok": True, "label": label, "output": out[:160]}))
    return 0


def delete_item(item_id: str) -> int:
    if not item_id:
        return 1
    items = load_store()
    filtered = [it for it in items if it.get("id") != item_id]
    if len(filtered) == len(items):
        return 1
    save_store(filtered)
    return 0


def clear_store() -> int:
    if STORE_PATH.is_file():
        STORE_PATH.unlink(missing_ok=True)
    if THUMB_DIR.is_dir():
        for f in THUMB_DIR.iterdir():
            try:
                f.unlink()
            except OSError:
                pass
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description="Sidr Wayland clipboard store")
    parser.add_argument("--record", action="store_true")
    parser.add_argument("--list", action="store_true")
    parser.add_argument("--copy", default="")
    parser.add_argument("--delete", default="")
    parser.add_argument("--transform", default="")
    parser.add_argument("--clear", action="store_true")
    args = parser.parse_args()

    if args.record:
        return record_clipboard()
    if args.list:
        return list_items()
    if args.copy:
        return copy_item(args.copy)
    if args.delete:
        return delete_item(args.delete)
    if args.transform:
        return transform_clipboard(args.transform)
    if args.clear:
        return clear_store()
    return 0


if __name__ == "__main__":
    sys.exit(main())
