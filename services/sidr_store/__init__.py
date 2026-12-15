"""Unified Sidr Store catalog, search, library aggregation, and multi-engine installer."""

from __future__ import annotations

import argparse
import json
import sys
from typing import Any

from .catalog import get_library, load_featured_catalog, search_store
from .installer import install_store_item, launch_store_item, uninstall_store_item
from .jobs import control_job, job_status, start_job

__all__ = [
    "get_library",
    "install_store_item",
    "launch_store_item",
    "load_featured_catalog",
    "main",
    "register_store_subparser",
    "search_store",
    "uninstall_store_item",
]


def register_store_subparser(subparsers: Any) -> Any:
    """Attach the ``store`` command tree to an argparse subparsers action."""
    p_store = subparsers.add_parser("store", help="Sidr Store unified app catalog & installer")
    store_sub = p_store.add_subparsers(dest="store_action", required=True)

    p_search = store_sub.add_parser("search", help="Search Native Linux, Windows, and Web Apps")
    p_search.add_argument("query", nargs="?", default="", help="Search query")
    p_search.add_argument("--engine", default="all", help="all | native_linux | windows | webapp")
    p_search.add_argument("--category", default="all", help="Category filter")
    p_search.add_argument("--offline", action="store_true", help="Skip live pacman/flatpak queries")
    p_search.add_argument("--json", action="store_true", help="Output JSON")

    p_inst = store_sub.add_parser("install", help="Install an app from the Store")
    p_inst.add_argument("target", help="Catalog ID, package name, .exe/.msix path, or URL")
    p_inst.add_argument("--engine", default="", help="Engine override")
    p_inst.add_argument("--name", default="", help="Custom Web App display name")
    p_inst.add_argument("--source", default="", help="Package source override")
    p_inst.add_argument("--remote", default="", help="Flatpak remote name")
    p_inst.add_argument("--stream", action="store_true", help="Emit JSONL progress lines")
    p_inst.add_argument("--json", action="store_true", help="Output JSON")

    p_rm = store_sub.add_parser("uninstall", help="Uninstall an installed Store app")
    p_rm.add_argument("target", help="Catalog ID, package name, prefix ID, or Web App slug")
    p_rm.add_argument("--engine", default="", help="Engine override")
    p_rm.add_argument("--source", default="", help="Package source override")
    p_rm.add_argument("--stream", action="store_true", help="Emit JSONL progress lines")
    p_rm.add_argument("--json", action="store_true", help="Output JSON")

    p_lib = store_sub.add_parser("library", help="List installed apps across all engines")
    p_lib.add_argument("--json", action="store_true", help="Output JSON")

    p_launch = store_sub.add_parser("launch", help="Launch an installed Store app")
    p_launch.add_argument("target", help="Catalog ID, package name, or Web App slug")
    p_launch.add_argument("--engine", default="", help="Engine override")
    p_launch.add_argument("--json", action="store_true", help="Output JSON")

    p_job = store_sub.add_parser(
        "job-start", help="Start a controllable background install/uninstall"
    )
    p_job.add_argument("action", choices=("install", "uninstall"))
    p_job.add_argument("target")
    p_job.add_argument("--engine", default="")
    p_job.add_argument("--name", default="")
    p_job.add_argument("--source", default="")
    p_job.add_argument("--remote", default="")
    p_job.add_argument("--json", action="store_true")
    p_status = store_sub.add_parser("job-status", help="Read Store job status")
    p_status.add_argument("job_id")
    p_status.add_argument("--json", action="store_true")
    p_control = store_sub.add_parser("job-control", help="Pause, resume, or cancel a Store job")
    p_control.add_argument("job_id")
    p_control.add_argument("action", choices=("pause", "resume", "cancel"))
    p_control.add_argument("--json", action="store_true")

    return p_store


def handle_store_args(args: argparse.Namespace) -> int:
    act = args.store_action
    as_json = bool(getattr(args, "json", False))

    if act == "search":
        res = search_store(
            args.query,
            engine=args.engine,
            category=args.category,
            include_live=not bool(args.offline),
        )
        if as_json:
            print(json.dumps(res, ensure_ascii=False))
        else:
            for it in res["items"]:
                mark = "[Installed]" if it.get("installed") else ""
                print(f"{it['id']:<22} {it['engine_badge']:<18} {it['name']} {mark}")
        return 0

    if act == "library":
        res = get_library()
        if as_json:
            print(json.dumps(res, ensure_ascii=False))
        else:
            for it in res["items"]:
                print(f"{it['id']:<24} {it['engine_badge']:<18} {it['name']}")
        return 0

    if act == "install":
        res = install_store_item(
            args.target,
            engine=args.engine,
            name=args.name,
            source_override=args.source,
            remote_override=args.remote,
            stream_stdout=bool(args.stream),
        )
        if as_json or args.stream:
            print(json.dumps(res, ensure_ascii=False))
        elif res.get("ok"):
            print(f"Installed {args.target} ({res.get('engine')})")
        else:
            sys.stderr.write(f"sidr-store: {res.get('error', 'Install failed')}\n")
        return 0 if res.get("ok") else 1

    if act == "uninstall":
        res = uninstall_store_item(
            args.target,
            engine=args.engine,
            source_override=args.source,
            stream_stdout=bool(args.stream),
        )
        if as_json or args.stream:
            print(json.dumps(res, ensure_ascii=False))
        elif res.get("ok"):
            print(f"Uninstalled {args.target}")
        else:
            sys.stderr.write(f"sidr-store: {res.get('error', 'Uninstall failed')}\n")
        return 0 if res.get("ok") else 1

    if act == "launch":
        res = launch_store_item(args.target, engine=args.engine)
        if as_json:
            print(json.dumps(res, ensure_ascii=False))
        return 0 if res.get("ok") else 1

    if act == "job-start":
        res = start_job(
            args.action,
            args.target,
            engine=args.engine,
            name=args.name,
            source=args.source,
            remote=args.remote,
        )
        print(json.dumps(res, ensure_ascii=False))
        return 0 if res.get("ok") else 1

    if act == "job-status":
        res = job_status(args.job_id)
        print(json.dumps(res, ensure_ascii=False))
        return 0 if res.get("ok") else 1

    if act == "job-control":
        res = control_job(args.job_id, args.action)
        print(json.dumps(res, ensure_ascii=False))
        return 0 if res.get("ok") else 1

    return 1


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="sidr-store", description="Sidr Store App Hub CLI")
    sub = parser.add_subparsers(dest="store_action", required=True)

    p_search = sub.add_parser("search")
    p_search.add_argument("query", nargs="?", default="")
    p_search.add_argument("--engine", default="all")
    p_search.add_argument("--category", default="all")
    p_search.add_argument("--offline", action="store_true")
    p_search.add_argument("--json", action="store_true")

    p_inst = sub.add_parser("install")
    p_inst.add_argument("target")
    p_inst.add_argument("--engine", default="")
    p_inst.add_argument("--name", default="")
    p_inst.add_argument("--source", default="")
    p_inst.add_argument("--remote", default="")
    p_inst.add_argument("--stream", action="store_true")
    p_inst.add_argument("--json", action="store_true")

    p_rm = sub.add_parser("uninstall")
    p_rm.add_argument("target")
    p_rm.add_argument("--engine", default="")
    p_rm.add_argument("--source", default="")
    p_rm.add_argument("--stream", action="store_true")
    p_rm.add_argument("--json", action="store_true")

    p_lib = sub.add_parser("library")
    p_lib.add_argument("--json", action="store_true")

    p_launch = sub.add_parser("launch")
    p_launch.add_argument("target")
    p_launch.add_argument("--engine", default="")
    p_launch.add_argument("--json", action="store_true")

    p_job = sub.add_parser("job-start")
    p_job.add_argument("action", choices=("install", "uninstall"))
    p_job.add_argument("target")
    p_job.add_argument("--engine", default="")
    p_job.add_argument("--name", default="")
    p_job.add_argument("--source", default="")
    p_job.add_argument("--remote", default="")
    p_job.add_argument("--json", action="store_true")
    p_status = sub.add_parser("job-status")
    p_status.add_argument("job_id")
    p_status.add_argument("--json", action="store_true")
    p_control = sub.add_parser("job-control")
    p_control.add_argument("job_id")
    p_control.add_argument("action", choices=("pause", "resume", "cancel"))
    p_control.add_argument("--json", action="store_true")

    args = parser.parse_args(argv)
    return handle_store_args(args)
