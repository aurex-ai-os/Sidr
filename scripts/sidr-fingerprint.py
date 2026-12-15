#!/usr/bin/env python3
"""Fingerprint (fprintd + PAM) manager for Sidr Settings, Lock Screen, SDDM, and sudo.

Detects fingerprint hardware via fprintd D-Bus/CLI, manages enrolled fingers
(enroll with live stage progress, verify, delete), persists preferences in
~/.config/ai-native-shell/fingerprint.json, and safely toggles pam_fprintd.so
in /etc/pam.d/{system-local-login,sddm,sudo} when invoked via pkexec.
"""

from __future__ import annotations

import argparse
import getpass
import json
import os
import re
import shutil
import subprocess
from pathlib import Path
from typing import Any

CONFIG_DIR = Path.home() / ".config" / "ai-native-shell"
CONFIG_PATH = CONFIG_DIR / "fingerprint.json"

FINGER_CHOICES: list[dict[str, str]] = [
    {"id": "right-index-finger", "label": "Right Index"},
    {"id": "left-index-finger", "label": "Left Index"},
    {"id": "right-thumb", "label": "Right Thumb"},
    {"id": "left-thumb", "label": "Left Thumb"},
    {"id": "right-middle-finger", "label": "Right Middle"},
    {"id": "left-middle-finger", "label": "Left Middle"},
    {"id": "right-ring-finger", "label": "Right Ring"},
    {"id": "left-ring-finger", "label": "Left Ring"},
    {"id": "right-little-finger", "label": "Right Little"},
    {"id": "left-little-finger", "label": "Left Little"},
]
VALID_FINGERS = frozenset(f["id"] for f in FINGER_CHOICES)

PAM_FILES: dict[str, Path] = {
    "login": Path("/etc/pam.d/system-local-login"),
    "sddm": Path("/etc/pam.d/sddm"),
    "sudo": Path("/etc/pam.d/sudo"),
}
PAM_LINE = "auth       sufficient   pam_fprintd.so # sidr-managed"


def default_config() -> dict[str, Any]:
    return {
        "schema_version": 1,
        "enabled": True,
        "auto_prompt_lockscreen": True,
        "preferred_finger": "right-index-finger",
        "enable_login": True,
        "enable_sddm": True,
        "enable_sudo": False,
    }


def sanitize_config(raw: dict[str, Any] | None) -> dict[str, Any]:
    cfg = default_config()
    if not isinstance(raw, dict):
        return cfg
    for key in ("enabled", "auto_prompt_lockscreen", "enable_login", "enable_sddm", "enable_sudo"):
        if isinstance(raw.get(key), bool):
            cfg[key] = raw[key]
    finger = str(raw.get("preferred_finger") or "right-index-finger").strip()
    if finger in VALID_FINGERS:
        cfg["preferred_finger"] = finger
    return cfg


def load_config(path: Path | None = None) -> dict[str, Any]:
    target = path or CONFIG_PATH
    if not target.is_file():
        return default_config()
    try:
        return sanitize_config(json.loads(target.read_text(encoding="utf-8")))
    except (OSError, json.JSONDecodeError):
        return default_config()


def save_config(cfg: dict[str, Any], path: Path | None = None) -> dict[str, Any]:
    clean = sanitize_config(cfg)
    target = path or CONFIG_PATH
    target.parent.mkdir(parents=True, exist_ok=True)
    tmp = target.with_name(target.name + ".tmp")
    tmp.write_text(json.dumps(clean, indent=2) + "\n", encoding="utf-8")
    os.replace(tmp, target)
    return clean


def _current_user() -> str:
    return os.environ.get("SUDO_USER") or os.environ.get("USER") or getpass.getuser()


FINGERPRINT_USB_VENDORS: dict[str, str] = {
    "06cb": "Synaptics",
    "27c6": "Goodix",
    "138a": "Validity/Synaptics",
    "04f3": "Elan",
    "1c7a": "EgisTec",
    "08ff": "AuthenTec",
    "147e": "Upek",
    "0483": "STMicroelectronics",
}

KNOWN_UNSUPPORTED_USB_READERS: dict[str, str] = {
    "06cb:00be": (
        "Synaptics Tudor/Prometheus USB fingerprint reader (06cb:00be) detected, "
        "which is not supported by mainline libfprint; requires libfprint-tod + synaTudor."
    ),
}


def detect_usb_fingerprint_hardware(sys_usb_root: Path | None = None) -> list[dict[str, str]]:
    """Scan sysfs USB devices for fingerprint sensors when fprintd reports none."""
    root = sys_usb_root or Path("/sys/bus/usb/devices")
    if not root.is_dir():
        return []
    found: list[dict[str, str]] = []
    seen_ids: set[str] = set()
    try:
        entries = sorted(root.iterdir(), key=lambda p: p.name)
    except OSError:
        return []
    for dev_dir in entries:
        vid_file = dev_dir / "idVendor"
        pid_file = dev_dir / "idProduct"
        if not (vid_file.is_file() and pid_file.is_file()):
            continue
        try:
            vid = vid_file.read_text(encoding="utf-8").strip().lower()
            pid = pid_file.read_text(encoding="utf-8").strip().lower()
        except OSError:
            continue
        usbid = f"{vid}:{pid}"
        if usbid in seen_ids:
            continue
        product = ""
        manufacturer = ""
        try:
            p_file = dev_dir / "product"
            if p_file.is_file():
                product = p_file.read_text(encoding="utf-8").strip()
            m_file = dev_dir / "manufacturer"
            if m_file.is_file():
                manufacturer = m_file.read_text(encoding="utf-8").strip()
        except OSError:
            pass
        looks_like_fp = (
            vid in FINGERPRINT_USB_VENDORS
            or usbid in KNOWN_UNSUPPORTED_USB_READERS
            or "fingerprint" in product.lower()
            or "biometric" in product.lower()
            or "tudor" in product.lower()
        )
        if not looks_like_fp:
            continue
        seen_ids.add(usbid)
        vendor_name = manufacturer or FINGERPRINT_USB_VENDORS.get(vid, "USB")
        label = product or f"{vendor_name} Fingerprint Sensor ({usbid})"
        found.append(
            {
                "id": usbid,
                "vendor": vendor_name,
                "product": label,
                "note": KNOWN_UNSUPPORTED_USB_READERS.get(usbid, ""),
            }
        )
    return found


def detect_fprintd_devices() -> list[dict[str, str]]:
    """Query D-Bus net.reactivated.Fprint.Manager for connected fingerprint readers."""
    devices: list[dict[str, str]] = []
    if not shutil.which("gdbus"):
        return devices
    try:
        res = subprocess.run(
            [
                "gdbus",
                "call",
                "--system",
                "--dest",
                "net.reactivated.Fprint",
                "--object-path",
                "/net/reactivated/Fprint/Manager",
                "--method",
                "net.reactivated.Fprint.Manager.GetDevices",
            ],
            check=False,
            capture_output=True,
            text=True,
            timeout=3,
        )
        if res.returncode == 0 and res.stdout:
            obj_paths = re.findall(r"/net/reactivated/Fprint/Device/\d+", res.stdout)
            for obj_path in obj_paths:
                name = "Fingerprint Reader"
                try:
                    info = subprocess.run(
                        [
                            "gdbus",
                            "call",
                            "--system",
                            "--dest",
                            "net.reactivated.Fprint",
                            "--object-path",
                            obj_path,
                            "--method",
                            "org.freedesktop.DBus.Properties.Get",
                            "net.reactivated.Fprint.Device",
                            "name",
                        ],
                        check=False,
                        capture_output=True,
                        text=True,
                        timeout=2,
                    )
                    m = re.search(r"<'([^']+)'>", info.stdout or "")
                    if m:
                        name = m.group(1)
                except (OSError, subprocess.SubprocessError):
                    name = "Fingerprint Reader"
                devices.append({"path": obj_path, "name": name})
    except (OSError, subprocess.SubprocessError):
        return devices
    return devices


def list_enrolled_fingers(user: str | None = None) -> tuple[list[str], str]:
    """Return (enrolled_fingers, diagnostic_error) via fprintd-list."""
    if not shutil.which("fprintd-list"):
        return [], "fprintd is not installed"
    target_user = user or _current_user()
    try:
        res = subprocess.run(
            ["fprintd-list", target_user],
            check=False,
            capture_output=True,
            text=True,
            timeout=5,
        )
    except (OSError, subprocess.SubprocessError) as exc:
        return [], str(exc)

    combined = (res.stdout or "") + "\n" + (res.stderr or "")
    if "No devices available" in combined:
        return [], "No fingerprint reader detected"
    if res.returncode != 0 and not res.stdout.strip():
        return [], (res.stderr or res.stdout).strip() or f"fprintd-list exited {res.returncode}"

    fingers: list[str] = []
    for line in (res.stdout or "").splitlines():
        m = re.match(r"^\s*-\s*#\d+:\s*([a-z0-9-]+)\s*$", line.strip())
        if m:
            fingers.append(m.group(1))
    return fingers, ""


def inspect_pam_status(pam_files: dict[str, Path] | None = None) -> dict[str, dict[str, Any]]:
    targets = pam_files or PAM_FILES
    out: dict[str, dict[str, Any]] = {}
    for key, path in targets.items():
        exists = path.is_file()
        enabled = False
        if exists:
            try:
                for line in path.read_text(encoding="utf-8").splitlines():
                    stripped = line.strip()
                    if stripped and not stripped.startswith("#") and "pam_fprintd.so" in stripped:
                        enabled = True
                        break
            except OSError:
                pass
        out[key] = {"path": str(path), "exists": exists, "enabled": enabled}
    return out


def update_pam_file_content(text: str, enable: bool) -> str:
    """Update only Sidr's own PAM rule and leave distro/admin rules intact."""
    lines = text.splitlines()
    cleaned = [ln for ln in lines if "# sidr-managed" not in ln]

    if not enable:
        return "\n".join(cleaned).rstrip() + "\n"

    # A distro may already have enabled fingerprint auth. Do not add a second
    # module invocation in that case.
    if any(
        ln.strip() and not ln.lstrip().startswith("#") and "pam_fprintd.so" in ln
        for ln in cleaned
    ):
        return "\n".join(cleaned).rstrip() + "\n"

    # Insert before the first auth rule so fingerprint is tried first with password fallback
    insert_idx = len(cleaned)
    for idx, ln in enumerate(cleaned):
        stripped = ln.strip()
        if stripped and not stripped.startswith("#") and stripped.startswith("auth"):
            insert_idx = idx
            break
    cleaned.insert(insert_idx, PAM_LINE)
    return "\n".join(cleaned).rstrip() + "\n"


def apply_pam_policy(
    *,
    login_enabled: bool,
    sddm_enabled: bool,
    sudo_enabled: bool,
    pam_files: dict[str, Path] | None = None,
) -> dict[str, Any]:
    targets = pam_files or PAM_FILES
    desired = {"login": login_enabled, "sddm": sddm_enabled, "sudo": sudo_enabled}
    updated: list[str] = []
    for key, path in targets.items():
        if not path.is_file():
            continue
        backup = path.with_name(path.name + ".sidr-backup")
        orig = path.read_text(encoding="utf-8")
        if not backup.exists():
            backup.write_text(orig, encoding="utf-8")
        next_text = update_pam_file_content(orig, desired[key])
        if next_text != orig:
            tmp = path.with_name(path.name + ".sidr-tmp")
            tmp.write_text(next_text, encoding="utf-8")
            os.chmod(tmp, path.stat().st_mode & 0o777)
            os.replace(tmp, path)
            updated.append(key)
    return {"ok": True, "updated": updated, "pam": inspect_pam_status(targets)}


def enroll_finger_stream(finger: str, user: str | None = None) -> int:
    if finger not in VALID_FINGERS:
        print(
            json.dumps({"event": "done", "ok": False, "error": f"Invalid finger: {finger}"}),
            flush=True,
        )
        return 1
    if not shutil.which("fprintd-enroll"):
        print(
            json.dumps({"event": "done", "ok": False, "error": "fprintd-enroll not installed"}),
            flush=True,
        )
        return 1
    target_user = user or _current_user()
    print(
        json.dumps(
            {
                "event": "start",
                "finger": finger,
                "message": "Touch and lift your finger repeatedly on the sensor…",
            }
        ),
        flush=True,
    )
    proc = subprocess.Popen(
        ["fprintd-enroll", "-f", finger, target_user],
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
        bufsize=1,
    )
    stages = 0
    last_msg = ""
    if proc.stdout is not None:
        for raw_line in proc.stdout:
            line = raw_line.strip()
            if not line:
                continue
            last_msg = line
            if "enroll-stage-passed" in line:
                stages += 1
                print(
                    json.dumps(
                        {
                            "event": "progress",
                            "stage": "enroll-stage-passed",
                            "completed": stages,
                            "message": f"Scan {stages} accepted — lift and touch again",
                        }
                    ),
                    flush=True,
                )
            elif (
                "enroll-retry-scan" in line
                or "enroll-swipe-too-short" in line
                or "enroll-finger-not-centered" in line
            ):
                print(
                    json.dumps(
                        {
                            "event": "retry",
                            "stage": line,
                            "completed": stages,
                            "message": "Try again — place finger flat on sensor",
                        }
                    ),
                    flush=True,
                )
            elif "enroll-completed" in line:
                print(
                    json.dumps(
                        {
                            "event": "progress",
                            "stage": "enroll-completed",
                            "completed": max(stages, 1),
                            "message": "Enrollment complete!",
                        }
                    ),
                    flush=True,
                )
    rc = proc.wait()
    enrolled, err = list_enrolled_fingers(target_user)
    ok = rc == 0 and finger in enrolled
    print(
        json.dumps(
            {
                "event": "done",
                "ok": ok,
                "finger": finger,
                "enrolledFingers": enrolled,
                "error": "" if ok else (err or last_msg or f"Enrollment failed (exit {rc})"),
            }
        ),
        flush=True,
    )
    return 0 if ok else 1


def verify_finger(user: str | None = None) -> dict[str, Any]:
    if not shutil.which("fprintd-verify"):
        return {"ok": False, "matched": False, "error": "fprintd-verify not installed"}
    target_user = user or _current_user()
    try:
        res = subprocess.run(
            ["fprintd-verify", target_user],
            check=False,
            capture_output=True,
            text=True,
            timeout=18,
        )
    except subprocess.TimeoutExpired:
        return {"ok": False, "matched": False, "error": "Timed out waiting for fingerprint"}
    out = (res.stdout or "") + "\n" + (res.stderr or "")
    matched = "verify-match" in out and res.returncode == 0
    return {
        "ok": matched,
        "matched": matched,
        "message": "Fingerprint matched!" if matched else (out.strip() or "No match"),
    }


def delete_finger(finger: str | None, user: str | None = None) -> dict[str, Any]:
    if not shutil.which("fprintd-delete"):
        return {"ok": False, "error": "fprintd-delete not installed"}
    target_user = user or _current_user()
    cmd = ["fprintd-delete", target_user]
    if finger:
        if finger not in VALID_FINGERS:
            return {"ok": False, "error": f"Invalid finger: {finger}"}
        cmd.extend(["-f", finger])
    res = subprocess.run(cmd, check=False, capture_output=True, text=True, timeout=8)
    enrolled, err = list_enrolled_fingers(target_user)
    ok = res.returncode == 0
    return {
        "ok": ok,
        "enrolledFingers": enrolled,
        "error": ""
        if ok
        else (res.stderr.strip() or err or f"Delete failed (exit {res.returncode})"),
    }


def collect_status(sys_usb_root: Path | None = None) -> dict[str, Any]:
    cfg = load_config()
    devices = detect_fprintd_devices()
    enrolled, list_err = list_enrolled_fingers()
    fprintd_installed = bool(shutil.which("fprintd-list") and shutil.which("fprintd-enroll"))
    usb_readers = detect_usb_fingerprint_hardware(sys_usb_root) if len(devices) == 0 else []
    diagnostic = list_err
    if len(devices) == 0 and usb_readers:
        specific_note = next((r["note"] for r in usb_readers if r.get("note")), "")
        if specific_note:
            diagnostic = specific_note
        else:
            first = usb_readers[0]
            diagnostic = (
                f"USB sensor {first['id']} ({first['product']}) detected, "
                "but fprintd/libfprint does not claim it."
            )
    pam_status = inspect_pam_status()
    return {
        "ok": True,
        "fprintdInstalled": fprintd_installed,
        "hasReader": len(devices) > 0,
        "usbHardwareDetected": len(usb_readers) > 0 or len(devices) > 0,
        "usbReaders": usb_readers,
        "devices": devices,
        "enrolledFingers": enrolled,
        "fingerChoices": FINGER_CHOICES,
        "diagnosticError": diagnostic,
        "pam": pam_status,
        "config": cfg,
    }


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Sidr Fingerprint Manager")
    sub = parser.add_subparsers(dest="cmd")
    sub.add_parser("status")
    sub.add_parser("get-config")
    p_save = sub.add_parser("save-config")
    p_save.add_argument("--json", required=True)
    p_enr = sub.add_parser("enroll")
    p_enr.add_argument("--finger", required=True)
    sub.add_parser("verify")
    p_del = sub.add_parser("delete")
    p_del.add_argument("--finger", default="")
    sub.add_parser("delete-all")
    p_pam = sub.add_parser("apply-pam")
    p_pam.add_argument("--login", type=int, choices=[0, 1], required=True)
    p_pam.add_argument("--sddm", type=int, choices=[0, 1], required=True)
    p_pam.add_argument("--sudo", type=int, choices=[0, 1], required=True)

    args = parser.parse_args(argv)
    if args.cmd == "status":
        print(json.dumps(collect_status()))
        return 0
    if args.cmd == "get-config":
        print(json.dumps({"ok": True, "config": load_config()}))
        return 0
    if args.cmd == "save-config":
        try:
            raw = json.loads(args.json)
        except json.JSONDecodeError as exc:
            print(json.dumps({"ok": False, "error": f"Invalid JSON: {exc}"}))
            return 1
        print(json.dumps({"ok": True, "config": save_config(raw)}))
        return 0
    if args.cmd == "enroll":
        return enroll_finger_stream(args.finger)
    if args.cmd == "verify":
        res = verify_finger()
        print(json.dumps(res))
        return 0 if res.get("ok") else 1
    if args.cmd == "delete":
        res = delete_finger(args.finger or None)
        print(json.dumps(res))
        return 0 if res.get("ok") else 1
    if args.cmd == "delete-all":
        res = delete_finger(None)
        print(json.dumps(res))
        return 0 if res.get("ok") else 1
    if args.cmd == "apply-pam":
        if os.geteuid() != 0:
            print(json.dumps({"ok": False, "error": "Root privileges required (run via pkexec)"}))
            return 1
        res = apply_pam_policy(
            login_enabled=bool(args.login),
            sddm_enabled=bool(args.sddm),
            sudo_enabled=bool(args.sudo),
        )
        print(json.dumps(res))
        return 0

    parser.print_help()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
