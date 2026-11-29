#!/usr/bin/env python3
"""Build a JSON clipboard index with cached thumbnails for cliphist images, videos, and file URIs."""

import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import urllib.parse

CACHE_ROOT = os.path.join(os.environ.get("XDG_CACHE_HOME") or os.path.expanduser("~/.cache"), "ai-native-shell")
THUMB_DIR = os.path.join(CACHE_ROOT, "clip-thumbs")
os.makedirs(THUMB_DIR, exist_ok=True)

IMAGE_EXTS = {".png", ".jpg", ".jpeg", ".webp", ".gif", ".bmp", ".tiff", ".tif", ".avif"}
VIDEO_EXTS = {".mp4", ".webm", ".mkv", ".mov", ".avi", ".m4v"}

IMG_RE = re.compile(r"^\[\[ binary data (.+?) (png|jpe?g|webp|gif|bmp|tiff?|avif)(?: (\d+x\d+))? \]\]$", re.I)
VID_RE = re.compile(r"^\[\[ (video/[a-z0-9.+-]+)\s+(.+?)\s*\|\s*(.+?)\s*\]\]$", re.I)


def make_video_thumb(video_path: str, thumb_path: str) -> bool:
    if os.path.isfile(thumb_path) and os.path.getsize(thumb_path) > 0:
        return True
    if not shutil.which("ffmpeg"):
        return False
    for seek in ("00:00:00.2", "0"):
        try:
            subprocess.run(
                ["ffmpeg", "-y", "-v", "error", "-ss", seek, "-i", video_path, "-vframes", "1", "-vf", "scale=320:-1", thumb_path],
                check=True,
                timeout=3,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
            )
            if os.path.isfile(thumb_path) and os.path.getsize(thumb_path) > 0:
                return True
        except Exception:
            continue
    return False


def decode_cliphist_image(raw_line: str, thumb_path: str) -> bool:
    if os.path.isfile(thumb_path) and os.path.getsize(thumb_path) > 0:
        return True
    try:
        proc = subprocess.run(
            ["cliphist", "decode"],
            input=(raw_line + "\n").encode("utf-8", errors="surrogateescape"),
            capture_output=True,
            timeout=3,
        )
        if proc.returncode == 0 and proc.stdout:
            tmp = thumb_path + ".tmp"
            with open(tmp, "wb") as f:
                f.write(proc.stdout)
            os.replace(tmp, thumb_path)
            return True
    except Exception:
        pass
    return False


def parse_local_media_path(preview: str):
    cand = preview.strip()
    if "\n" in cand or not cand:
        return None
    if cand.startswith("file://"):
        parsed = urllib.parse.urlparse(cand)
        cand = urllib.parse.unquote(parsed.path)
    elif not cand.startswith("/"):
        return None
    if not os.path.isfile(cand):
        return None
    ext = os.path.splitext(cand)[1].lower()
    if ext in IMAGE_EXTS:
        return ("file-image", cand, ext.lstrip("."))
    if ext in VIDEO_EXTS:
        return ("file-video", cand, ext.lstrip("."))
    return None


def main() -> int:
    try:
        res = subprocess.run(["cliphist", "list"], capture_output=True, text=True, timeout=4)
    except Exception:
        print("[]")
        return 0

    lines = [ln for ln in res.stdout.splitlines() if ln.strip()]
    items = []
    fresh_decodes = 0
    fresh_vid_thumbs = 0
    seen_thumbs = set()

    for line in lines[:200]:
        tab_idx = line.find("\t")
        if tab_idx < 0:
            item_id = ""
            preview = line.strip()
        else:
            item_id = line[:tab_idx].strip()
            preview = line[tab_idx + 1:].strip()

        vid_m = VID_RE.match(preview)
        if vid_m:
            mime_type = vid_m.group(1).lower()
            meta = vid_m.group(2).strip()
            video_path = vid_m.group(3).strip()
            if not os.path.isfile(video_path):
                continue
            stem = os.path.splitext(os.path.basename(video_path))[0]
            thumb_path = os.path.join(THUMB_DIR, f"vid_{stem}.jpg")
            seen_thumbs.add(thumb_path)
            if not os.path.isfile(thumb_path) and fresh_vid_thumbs < 12:
                if make_video_thumb(video_path, thumb_path):
                    fresh_vid_thumbs += 1
            fmt = mime_type.split("/", 1)[-1].upper()
            meta_clean = " · ".join(meta.split())
            items.append({
                "raw": line,
                "kind": "video",
                "preview": f"Screen Video ({fmt})",
                "meta": f"{fmt} · {meta_clean}" if meta_clean else fmt,
                "thumbPath": thumb_path if os.path.isfile(thumb_path) else "",
                "videoPath": video_path,
                "mimeType": mime_type,
                "searchText": f"video {fmt} {meta_clean} {os.path.basename(video_path)}".lower(),
            })
            continue

        img_m = IMG_RE.match(preview)
        if img_m:
            size_str = img_m.group(1).strip()
            fmt = img_m.group(2).lower()
            dims = (img_m.group(3) or "").strip()
            safe_id = re.sub(r"[^a-zA-Z0-9_-]", "", item_id) or hashlib.sha1(line.encode()).hexdigest()[:12]
            thumb_path = os.path.join(THUMB_DIR, f"ch_{safe_id}.{fmt}")
            seen_thumbs.add(thumb_path)
            if not os.path.isfile(thumb_path) and fresh_decodes < 40:
                if decode_cliphist_image(line, thumb_path):
                    fresh_decodes += 1
            parts = [fmt.upper()]
            if dims:
                parts.append(dims)
            if size_str:
                parts.append(size_str)
            meta_text = " · ".join(parts)
            items.append({
                "raw": line,
                "kind": "image",
                "preview": f"Image · {dims}" if dims else f"Image · {fmt.upper()}",
                "meta": meta_text,
                "thumbPath": thumb_path if os.path.isfile(thumb_path) else "",
                "videoPath": "",
                "mimeType": f"image/{'jpeg' if fmt == 'jpg' else fmt}",
                "searchText": f"image {fmt} {dims} {size_str} binary".lower(),
            })
            continue

        local_media = parse_local_media_path(preview)
        if local_media:
            m_kind, local_path, ext = local_media
            fname = os.path.basename(local_path)
            if m_kind == "file-image":
                items.append({
                    "raw": line,
                    "kind": "file-image",
                    "preview": fname,
                    "meta": f"IMAGE FILE · {ext.upper()}",
                    "thumbPath": local_path,
                    "videoPath": "",
                    "mimeType": f"image/{ext}",
                    "searchText": f"image file {fname} {ext} {local_path}".lower(),
                })
            else:
                st = os.stat(local_path)
                sig = hashlib.sha256(f"{local_path}:{st.st_mtime_ns}".encode()).hexdigest()[:16]
                thumb_path = os.path.join(THUMB_DIR, f"file_{sig}.jpg")
                seen_thumbs.add(thumb_path)
                if not os.path.isfile(thumb_path) and fresh_vid_thumbs < 12:
                    if make_video_thumb(local_path, thumb_path):
                        fresh_vid_thumbs += 1
                items.append({
                    "raw": line,
                    "kind": "file-video",
                    "preview": fname,
                    "meta": f"VIDEO FILE · {ext.upper()}",
                    "thumbPath": thumb_path if os.path.isfile(thumb_path) else "",
                    "videoPath": local_path,
                    "mimeType": f"video/{ext}",
                    "searchText": f"video file {fname} {ext} {local_path}".lower(),
                })
            continue

        items.append({
            "raw": line,
            "kind": "text",
            "preview": preview,
            "meta": "",
            "thumbPath": "",
            "videoPath": "",
            "mimeType": "text/plain",
            "searchText": preview.lower(),
        })

    # Prune stale cached ch_*/file_* thumbnails no longer referenced
    try:
        for fn in os.listdir(THUMB_DIR):
            fp = os.path.join(THUMB_DIR, fn)
            if fp not in seen_thumbs and (fn.startswith("ch_") or fn.startswith("file_") or fn.startswith("vid_")):
                os.remove(fp)
    except Exception:
        pass

    print(json.dumps(items, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    sys.exit(main())
