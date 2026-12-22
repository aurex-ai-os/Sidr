#!/usr/bin/env python3
"""Sidr GitHub Updater backend.

Provides JSON CLI subcommands for checking GitHub repository commits/releases,
inspecting local vs. remote versions, installing user-selected updates, and
restoring the previous revision if requested.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import subprocess
import sys
import urllib.error
import urllib.request
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

REPO_ROOT = Path(os.environ.get("SIDR_REPO_DIR") or Path(__file__).resolve().parent.parent)
CACHE_DIR = Path(os.environ.get("XDG_CACHE_HOME") or (Path.home() / ".cache")) / "ai-native-shell"
STATE_PATH = CACHE_DIR / "update-state.json"
QS_SYMLINK = Path.home() / ".config" / "quickshell" / "ai-native-shell"


def run_git(args: list[str], cwd: Path | None = None, timeout: int = 20) -> subprocess.CompletedProcess[str]:
    target_cwd = REPO_ROOT if cwd is None else cwd
    env = os.environ.copy()
    env.setdefault("GIT_TERMINAL_PROMPT", "0")
    return subprocess.run(
        ["git", "-C", str(target_cwd), *args],
        capture_output=True,
        text=True,
        timeout=timeout,
        env=env,
    )


def parse_github_slug(remote_url: str) -> str:
    url = (remote_url or "").strip()
    if not url:
        return ""
    # Match HTTPS, SSH (git@github.com:owner/repo.git), or ssh:// URLs
    m = re.search(r"github\.com[:/]([^/\s]+/[^/\s]+?)(?:\.git)?/?$", url)
    return m.group(1) if m else ""


def github_https_url(slug: str, remote_url: str = "") -> str:
    if slug:
        return f"https://github.com/{slug}"
    if remote_url.startswith(("http://", "https://")):
        return remote_url.removesuffix(".git")
    return ""


def load_cached_state() -> dict[str, Any]:
    try:
        if STATE_PATH.is_file():
            data = json.loads(STATE_PATH.read_text(encoding="utf-8"))
            if isinstance(data, dict):
                return data
    except Exception:
        pass
    return {}


def save_cached_state(data: dict[str, Any]) -> None:
    try:
        CACHE_DIR.mkdir(parents=True, exist_ok=True)
        STATE_PATH.write_text(json.dumps(data, indent=2), encoding="utf-8")
    except Exception:
        pass


def fetch_github_json(url: str, timeout: int = 10) -> Any:
    req = urllib.request.Request(
        url,
        headers={
            "Accept": "application/vnd.github+json",
            "User-Agent": "Sidr-GitHub-Updater/1.0",
        },
    )
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return json.loads(resp.read().decode("utf-8", errors="replace"))


def get_local_git_info(cwd: Path | None = None) -> dict[str, Any]:
    target_cwd = REPO_ROOT if cwd is None else cwd
    if not (target_cwd / ".git").exists():
        return {
            "isGitRepo": False,
            "error": f"Not a git repository: {target_cwd}",
        }

    remote_res = run_git(["remote", "get-url", "origin"], cwd=target_cwd)
    remote_url = remote_res.stdout.strip() if remote_res.returncode == 0 else ""
    slug = parse_github_slug(remote_url)
    repo_url = github_https_url(slug, remote_url)

    branch_res = run_git(["symbolic-ref", "--short", "HEAD"], cwd=target_cwd)
    detached = branch_res.returncode != 0
    branch = branch_res.stdout.strip() if not detached else ""
    if not branch:
        # Try finding default origin branch (main/master)
        sym = run_git(["symbolic-ref", "--short", "refs/remotes/origin/HEAD"], cwd=target_cwd)
        if sym.returncode == 0 and "/" in sym.stdout.strip():
            branch = sym.stdout.strip().split("/", 1)[1]
        else:
            branch = "main"

    sha_res = run_git(["rev-parse", "HEAD"], cwd=target_cwd)
    local_sha = sha_res.stdout.strip() if sha_res.returncode == 0 else ""
    short_sha = local_sha[:7] if local_sha else ""

    exact_tag_res = run_git(["describe", "--tags", "--exact-match", "HEAD"], cwd=target_cwd)
    exact_tag = exact_tag_res.stdout.strip() if exact_tag_res.returncode == 0 else ""
    nearest_tag_res = run_git(["describe", "--tags", "--abbrev=7"], cwd=target_cwd)
    nearest_tag = nearest_tag_res.stdout.strip() if nearest_tag_res.returncode == 0 else ""

    count_res = run_git(["rev-list", "--count", "HEAD"], cwd=target_cwd)
    commit_count = int(count_res.stdout.strip()) if count_res.returncode == 0 and count_res.stdout.strip().isdigit() else 0

    meta_res = run_git(["log", "-1", "--pretty=format:%s%x1f%an%x1f%ar%x1f%cI"], cwd=target_cwd)
    subject, author, rel_date, iso_date = "", "", "", ""
    if meta_res.returncode == 0:
        parts = meta_res.stdout.split("\x1f")
        if len(parts) >= 4:
            subject, author, rel_date, iso_date = parts[0], parts[1], parts[2], parts[3]

    dirty_res = run_git(["status", "--porcelain"], cwd=target_cwd)
    dirty_lines = [line for line in dirty_res.stdout.splitlines() if line.strip()] if dirty_res.returncode == 0 else []

    if exact_tag:
        local_version = exact_tag
    elif nearest_tag:
        local_version = nearest_tag
    else:
        local_version = f"r{commit_count} ({short_sha})" if commit_count > 0 else (short_sha or "unknown")

    return {
        "isGitRepo": True,
        "repoRoot": str(target_cwd),
        "remoteUrl": remote_url,
        "repoSlug": slug,
        "repoUrl": repo_url,
        "branch": branch,
        "detached": detached,
        "localSha": local_sha,
        "localShortSha": short_sha,
        "localTag": exact_tag or nearest_tag,
        "localVersion": local_version,
        "commitCount": commit_count,
        "localSubject": subject,
        "localAuthor": author,
        "localDate": rel_date,
        "localIsoDate": iso_date,
        "dirty": len(dirty_lines) > 0,
        "dirtyCount": len(dirty_lines),
        "dirtyFiles": dirty_lines[:30],
        "quickshellSymlinkExists": QS_SYMLINK.exists() or QS_SYMLINK.is_symlink(),
    }


def _collect_commit_log(rev_range: str, cwd: Path | None = None, limit: int = 20) -> list[dict[str, str]]:
    target_cwd = REPO_ROOT if cwd is None else cwd
    res = run_git(
        ["log", rev_range, f"-n{limit}", "--pretty=format:%H%x1f%h%x1f%s%x1f%an%x1f%ar"],
        cwd=target_cwd,
    )
    if res.returncode != 0:
        return []
    commits: list[dict[str, str]] = []
    for line in res.stdout.splitlines():
        if not line.strip():
            continue
        parts = line.split("\x1f")
        if len(parts) >= 5:
            commits.append(
                {
                    "sha": parts[0],
                    "shortSha": parts[1],
                    "subject": parts[2],
                    "author": parts[3],
                    "date": parts[4],
                }
            )
    return commits


def _build_whats_new(
    commits: list[dict[str, str]],
    newer_release: dict[str, Any] | None,
    behind: int,
    diff_stat: str = "",
) -> tuple[list[dict[str, str]], list[str], str]:
    """Return structured what's-new entries, bullet strings, and a concise summary."""
    whats_new: list[dict[str, str]] = []
    changelog_lines: list[str] = []

    if commits:
        for entry in commits[:8]:
            short_sha = str(entry.get("shortSha") or "").strip()
            subject = str(entry.get("subject") or "").strip()
            author = str(entry.get("author") or "").strip()
            rel_date = str(entry.get("date") or "").strip()
            if not subject:
                continue
            whats_new.append(
                {
                    "shortSha": short_sha,
                    "subject": subject,
                    "author": author,
                    "date": rel_date,
                }
            )
            prefix = f"{short_sha} — " if short_sha else ""
            changelog_lines.append(f"{prefix}{subject}")

        subjects = [item["subject"] for item in whats_new[:3]]
        summary = " · ".join(subjects)
        if len(summary) > 150:
            summary = summary[:147].rstrip() + "..."
        extra = max(0, behind - len(whats_new[:3]))
        if extra > 0:
            summary = f"{summary} (+{extra} more)" if summary else f"{behind} new commit(s)"
        elif not summary and diff_stat:
            summary = diff_stat
        return whats_new, changelog_lines, summary

    if newer_release:
        rel_tag = str(newer_release.get("tag") or "release").strip()
        rel_name = str(newer_release.get("name") or rel_tag).strip()
        rel_body = str(newer_release.get("body") or "").strip()
        for raw_line in rel_body.splitlines():
            cleaned = re.sub(r"^\s*(?:[-*•]+|\d+\.|#+)\s*", "", raw_line).strip()
            if not cleaned:
                continue
            whats_new.append(
                {
                    "shortSha": rel_tag,
                    "subject": cleaned,
                    "author": "",
                    "date": str(newer_release.get("publishedAt") or "")[:10],
                }
            )
            changelog_lines.append(cleaned)
            if len(whats_new) >= 8:
                break
        summary = whats_new[0]["subject"] if whats_new else f"Release {rel_name} is available on GitHub"
        if len(summary) > 150:
            summary = summary[:147].rstrip() + "..."
        return whats_new, changelog_lines, summary

    return [], [], ""


def _is_ancestor(ancestor_ref: str, descendant_ref: str = "HEAD", cwd: Path | None = None) -> bool:
    target_cwd = REPO_ROOT if cwd is None else cwd
    res = run_git(["merge-base", "--is-ancestor", f"{ancestor_ref}^{{commit}}", descendant_ref], cwd=target_cwd)
    return res.returncode == 0


def _collect_remote_comparison(local_info: dict[str, Any], cwd: Path | None = None) -> dict[str, Any]:
    target_cwd = REPO_ROOT if cwd is None else cwd
    branch = local_info.get("branch") or "main"
    remote_ref = f"origin/{branch}"
    verify = run_git(["rev-parse", "--verify", remote_ref], cwd=target_cwd)
    if verify.returncode != 0:
        return {
            "remoteRefExists": False,
            "remoteRef": remote_ref,
            "aheadCount": 0,
            "behindCount": 0,
            "remoteSha": "",
            "remoteShortSha": "",
            "remoteSubject": "",
            "remoteAuthor": "",
            "remoteDate": "",
            "remoteCommitCount": 0,
            "commits": [],
            "diffStat": "",
        }

    remote_sha = verify.stdout.strip()
    counts_res = run_git(["rev-list", "--left-right", "--count", f"HEAD...{remote_ref}"], cwd=target_cwd)
    ahead, behind = 0, 0
    if counts_res.returncode == 0:
        parts = counts_res.stdout.strip().split()
        if len(parts) == 2 and parts[0].isdigit() and parts[1].isdigit():
            ahead, behind = int(parts[0]), int(parts[1])

    rcount_res = run_git(["rev-list", "--count", remote_ref], cwd=target_cwd)
    remote_count = int(rcount_res.stdout.strip()) if rcount_res.returncode == 0 and rcount_res.stdout.strip().isdigit() else 0

    meta_res = run_git(["log", "-1", remote_ref, "--pretty=format:%s%x1f%an%x1f%ar%x1f%cI"], cwd=target_cwd)
    r_subj, r_auth, r_date, r_iso = "", "", "", ""
    if meta_res.returncode == 0:
        parts = meta_res.stdout.split("\x1f")
        if len(parts) >= 4:
            r_subj, r_auth, r_date, r_iso = parts[0], parts[1], parts[2], parts[3]

    commits = _collect_commit_log(f"HEAD..{remote_ref}", cwd=target_cwd) if behind > 0 else []
    diff_stat = ""
    if behind > 0:
        ds = run_git(["diff", "--shortstat", f"HEAD..{remote_ref}"], cwd=target_cwd)
        if ds.returncode == 0:
            diff_stat = ds.stdout.strip()

    return {
        "remoteRefExists": True,
        "remoteRef": remote_ref,
        "aheadCount": ahead,
        "behindCount": behind,
        "remoteSha": remote_sha,
        "remoteShortSha": remote_sha[:7],
        "remoteSubject": r_subj,
        "remoteAuthor": r_auth,
        "remoteDate": r_date,
        "remoteIsoDate": r_iso,
        "remoteCommitCount": remote_count,
        "commits": commits,
        "diffStat": diff_stat,
    }


def _fetch_github_releases_and_tags(slug: str) -> tuple[list[dict[str, Any]], str]:
    if not slug:
        return [], ""
    releases: list[dict[str, Any]] = []
    api_error = ""
    try:
        raw_releases = fetch_github_json(f"https://api.github.com/repos/{slug}/releases?per_page=8")
        if isinstance(raw_releases, list):
            for rel in raw_releases:
                if not isinstance(rel, dict) or rel.get("draft"):
                    continue
                tag = str(rel.get("tag_name") or "").strip()
                if not tag:
                    continue
                releases.append(
                    {
                        "kind": "release",
                        "tag": tag,
                        "name": str(rel.get("name") or tag),
                        "body": str(rel.get("body") or "").strip(),
                        "publishedAt": str(rel.get("published_at") or rel.get("created_at") or ""),
                        "url": str(rel.get("html_url") or ""),
                        "prerelease": bool(rel.get("prerelease")),
                    }
                )
    except Exception as exc:
        api_error = str(exc)

    if not releases:
        try:
            raw_tags = fetch_github_json(f"https://api.github.com/repos/{slug}/tags?per_page=8")
            if isinstance(raw_tags, list):
                for tag_obj in raw_tags:
                    if not isinstance(tag_obj, dict):
                        continue
                    tag = str(tag_obj.get("name") or "").strip()
                    if not tag:
                        continue
                    commit_obj = tag_obj.get("commit") if isinstance(tag_obj.get("commit"), dict) else {}
                    releases.append(
                        {
                            "kind": "tag",
                            "tag": tag,
                            "name": tag,
                            "body": "",
                            "publishedAt": "",
                            "url": f"https://github.com/{slug}/releases/tag/{tag}",
                            "prerelease": False,
                            "sha": str(commit_obj.get("sha") or ""),
                        }
                    )
        except Exception as exc:
            if not api_error:
                api_error = str(exc)

    return releases, api_error


def build_status_payload(fetch_remote: bool) -> dict[str, Any]:
    local_info = get_local_git_info()
    cached = load_cached_state()
    if not local_info.get("isGitRepo"):
        return {
            "ok": False,
            **local_info,
            "statusKind": "error",
            "statusMessage": local_info.get("error", "Not a git repository"),
            "updateAvailable": False,
            "startupRemindEligible": False,
            "commits": [],
            "whatsNew": [],
            "changelogLines": [],
            "whatsNewSummary": "",
            "releases": [],
            "targets": [],
            "lastChecked": cached.get("lastChecked", ""),
            "lastUpdatePreviousSha": cached.get("lastUpdatePreviousSha", ""),
            "lastUpdatePreviousBranch": cached.get("lastUpdatePreviousBranch", ""),
        }

    fetch_error = ""
    api_error = ""
    releases: list[dict[str, Any]] = cached.get("releases", []) if isinstance(cached.get("releases"), list) else []
    last_checked = str(cached.get("lastChecked") or "")

    if fetch_remote:
        try:
            f_res = run_git(["fetch", "--tags", "--prune", "origin"], timeout=25)
            if f_res.returncode != 0:
                fetch_error = (f_res.stderr or f_res.stdout or "git fetch failed").strip()
        except subprocess.TimeoutExpired:
            fetch_error = "Timed out while contacting GitHub (git fetch)"
        except Exception as exc:
            fetch_error = str(exc)

        slug = local_info.get("repoSlug", "")
        if slug:
            fetched_releases, api_error = _fetch_github_releases_and_tags(slug)
            if fetched_releases or not api_error:
                releases = fetched_releases

        last_checked = datetime.now(timezone.utc).astimezone().strftime("%Y-%m-%d %H:%M")

    comp = _collect_remote_comparison(local_info)
    behind = int(comp.get("behindCount", 0))
    ahead = int(comp.get("aheadCount", 0))
    branch = local_info.get("branch", "main")
    remote_ref = comp.get("remoteRef", f"origin/{branch}")

    # Annotate release tags against local git history
    annotated_releases: list[dict[str, Any]] = []
    newer_release: dict[str, Any] | None = None
    for rel in releases:
        if not isinstance(rel, dict):
            continue
        tag = str(rel.get("tag") or "")
        installed = False
        is_current = tag != "" and tag == local_info.get("localTag")
        if tag:
            if is_current or _is_ancestor(f"refs/tags/{tag}"):
                installed = True
        entry = {
            **rel,
            "installed": installed,
            "isCurrent": is_current,
        }
        annotated_releases.append(entry)
        if not installed and newer_release is None:
            newer_release = entry

    remote_count = int(comp.get("remoteCommitCount", 0))
    remote_short = comp.get("remoteShortSha", "")
    latest_tag = annotated_releases[0]["tag"] if annotated_releases else ""
    if latest_tag and (behind == 0 or (newer_release and newer_release.get("tag") == latest_tag)):
        remote_version = latest_tag
    elif remote_count > 0 and remote_short:
        remote_version = f"r{remote_count} ({remote_short})"
    else:
        remote_version = remote_short or local_info.get("localVersion", "")

    update_available = behind > 0 or newer_release is not None
    if fetch_error and not comp.get("remoteRefExists"):
        status_kind = "error"
        status_msg = fetch_error
    elif behind > 0 and ahead > 0:
        status_kind = "diverged"
        status_msg = f"Local branch has {ahead} local and {behind} GitHub commit(s)"
        update_available = True
    elif behind > 0:
        status_kind = "update_available"
        ver_label = f" ({remote_version})" if remote_version else ""
        status_msg = f"{behind} new commit{'s' if behind != 1 else ''} available on GitHub{ver_label}"
    elif newer_release is not None:
        status_kind = "update_available"
        status_msg = f"New GitHub release {newer_release['tag']} is available"
    elif ahead > 0:
        status_kind = "ahead"
        status_msg = f"Up to date with GitHub (+{ahead} unpushed local commit{'s' if ahead != 1 else ''})"
    elif local_info.get("detached"):
        status_kind = "detached"
        status_msg = f"Pinned at {local_info.get('localVersion')} (detached HEAD)"
    elif fetch_error:
        status_kind = "error"
        status_msg = fetch_error
    else:
        status_kind = "up_to_date"
        status_msg = "Sidr is up to date with GitHub"

    targets: list[dict[str, str]] = []
    if comp.get("remoteRefExists"):
        label = f"Latest on GitHub ({branch} · {remote_version})"
        if behind == 0 and not local_info.get("detached"):
            label = f"Latest {branch} ({remote_version} · Installed)"
        targets.append(
            {
                "id": remote_ref,
                "kind": "branch",
                "label": label,
                "ref": remote_ref,
            }
        )
    for rel in annotated_releases[:6]:
        tag = rel.get("tag", "")
        if not tag:
            continue
        suffix = " · Current" if rel.get("isCurrent") else (" · Installed" if rel.get("installed") else " · New")
        targets.append(
            {
                "id": f"refs/tags/{tag}",
                "kind": "tag",
                "label": f"{rel.get('name') or tag} ({tag}{suffix})",
                "ref": f"refs/tags/{tag}",
            }
        )

    slug = local_info.get("repoSlug", "")
    compare_url = ""
    if slug and local_info.get("localShortSha") and remote_short and local_info.get("localSha") != comp.get("remoteSha"):
        compare_url = f"https://github.com/{slug}/compare/{local_info['localShortSha']}...{remote_short}"

    recommended_target = ""
    update_key = ""
    if update_available:
        if newer_release is not None and behind == 0 and newer_release.get("tag"):
            recommended_target = f"refs/tags/{newer_release['tag']}"
            update_key = f"tag:{newer_release['tag']}"
        elif comp.get("remoteSha"):
            recommended_target = remote_ref
            update_key = f"sha:{comp['remoteSha']}"
        elif newer_release is not None and newer_release.get("tag"):
            recommended_target = f"refs/tags/{newer_release['tag']}"
            update_key = f"tag:{newer_release['tag']}"

    last_notified_key = str(cached.get("lastNotifiedKey") or "")
    is_new_unnotified = bool(update_available and update_key and update_key != last_notified_key)
    whats_new, changelog_lines, whats_new_summary = _build_whats_new(
        comp.get("commits", []),
        newer_release,
        behind,
        str(comp.get("diffStat") or ""),
    )

    payload = {
        "ok": status_kind != "error",
        **local_info,
        **comp,
        "remoteVersion": remote_version,
        "updateAvailable": update_available,
        "startupRemindEligible": bool(update_available),
        "updateKey": update_key,
        "recommendedTarget": recommended_target,
        "isNewUnnotifiedUpdate": is_new_unnotified,
        "lastNotifiedKey": last_notified_key,
        "whatsNew": whats_new,
        "changelogLines": changelog_lines,
        "whatsNewSummary": whats_new_summary,
        "statusKind": status_kind,
        "statusMessage": status_msg,
        "fetchError": fetch_error,
        "apiError": api_error,
        "releases": annotated_releases,
        "latestRelease": annotated_releases[0] if annotated_releases else None,
        "newerRelease": newer_release,
        "targets": targets,
        "compareUrl": compare_url,
        "lastChecked": last_checked,
        "lastUpdatePreviousSha": cached.get("lastUpdatePreviousSha", ""),
        "lastUpdatePreviousBranch": cached.get("lastUpdatePreviousBranch", ""),
    }

    if fetch_remote:
        cache_update = {
            **cached,
            "lastChecked": last_checked,
            "releases": annotated_releases,
        }
        save_cached_state(cache_update)

    return payload


def _refresh_executables() -> None:
    for subdir in ("scripts", "bin"):
        d = REPO_ROOT / subdir
        if not d.is_dir():
            continue
        for p in d.iterdir():
            if p.is_file() and (subdir == "bin" or p.suffix in (".sh", ".py") or p.name == "sidr"):
                try:
                    p.chmod(p.stat().st_mode | 0o755)
                except Exception:
                    pass


def install_update(target_ref: str, stash_dirty: bool, sync_config: bool) -> dict[str, Any]:
    local_info = get_local_git_info()
    if not local_info.get("isGitRepo"):
        return {"ok": False, "message": local_info.get("error", "Not a git repository"), "log": ""}

    logs: list[str] = []
    branch = local_info.get("branch") or "main"
    old_sha = local_info.get("localSha", "")
    old_short = local_info.get("localShortSha", "")
    old_branch = "" if local_info.get("detached") else branch
    target = (target_ref or f"origin/{branch}").strip()

    if local_info.get("dirty"):
        if not stash_dirty:
            return {
                "ok": False,
                "needsStash": True,
                "dirtyCount": local_info.get("dirtyCount", 0),
                "dirtyFiles": local_info.get("dirtyFiles", []),
                "message": "Repository has local uncommitted changes. Enable auto-stash to proceed safely.",
                "log": "",
            }
        ts = datetime.now().strftime("%Y%m%d-%H%M%S")
        stash_res = run_git(["stash", "push", "-u", "-m", f"sidr-updater auto-stash {ts}"], timeout=25)
        logs.append(f"$ git stash push -u\n{(stash_res.stdout + stash_res.stderr).strip()}")
        if stash_res.returncode != 0:
            return {
                "ok": False,
                "message": f"Failed to stash local changes: {stash_res.stderr.strip()}",
                "log": "\n\n".join(logs),
            }

    fetch_res = run_git(["fetch", "--tags", "--prune", "origin"], timeout=30)
    logs.append(f"$ git fetch --tags --prune origin\n{(fetch_res.stdout + fetch_res.stderr).strip()}")
    if fetch_res.returncode != 0:
        return {
            "ok": False,
            "message": f"Failed to fetch from GitHub: {fetch_res.stderr.strip()}",
            "log": "\n\n".join(logs),
        }

    is_tag_target = target.startswith("refs/tags/")
    if is_tag_target:
        tag_name = target.removeprefix("refs/tags/")
        co_res = run_git(["checkout", "--detach", target], timeout=25)
        logs.append(f"$ git checkout --detach {target}\n{(co_res.stdout + co_res.stderr).strip()}")
        if co_res.returncode != 0:
            return {
                "ok": False,
                "message": f"Failed to switch to {tag_name}: {(co_res.stderr or co_res.stdout).strip()}",
                "log": "\n\n".join(logs),
            }
    else:
        if target.startswith("origin/"):
            target_branch = target.removeprefix("origin/")
        else:
            target_branch = target
        if local_info.get("detached") or branch != target_branch:
            co_b = run_git(["checkout", target_branch], timeout=25)
            logs.append(f"$ git checkout {target_branch}\n{(co_b.stdout + co_b.stderr).strip()}")
            if co_b.returncode != 0:
                return {
                    "ok": False,
                    "message": f"Failed to switch to branch {target_branch}: {(co_b.stderr or co_b.stdout).strip()}",
                    "log": "\n\n".join(logs),
                }
        pull_res = run_git(["pull", "--ff-only", "origin", target_branch], timeout=35)
        logs.append(f"$ git pull --ff-only origin {target_branch}\n{(pull_res.stdout + pull_res.stderr).strip()}")
        if pull_res.returncode != 0:
            return {
                "ok": False,
                "diverged": True,
                "message": "Fast-forward pull failed because local history diverged from GitHub. Resolve in git or stash/reset manually.",
                "log": "\n\n".join(logs),
            }

    _refresh_executables()
    logs.append("$ chmod +x scripts/*.sh scripts/*.py bin/*")

    if sync_config and (REPO_ROOT / "install.sh").is_file():
        sync_res = subprocess.run(
            ["bash", str(REPO_ROOT / "install.sh"), "--config-only", "--yes"],
            cwd=str(REPO_ROOT),
            capture_output=True,
            text=True,
            timeout=90,
        )
        out = (sync_res.stdout + "\n" + sync_res.stderr).strip()
        logs.append(f"$ ./install.sh --config-only --yes\n{out}")
        if sync_res.returncode != 0:
            return {
                "ok": False,
                "message": f"Git update applied, but config sync returned exit {sync_res.returncode}.",
                "log": "\n\n".join(logs),
            }

    new_info = get_local_git_info()
    new_sha = new_info.get("localSha", "")
    new_short = new_info.get("localShortSha", "")

    cached = load_cached_state()
    if old_sha and old_sha != new_sha:
        cached["lastUpdatePreviousSha"] = old_sha
        cached["lastUpdatePreviousBranch"] = old_branch
        save_cached_state(cached)

    status = build_status_payload(fetch_remote=False)
    changed = old_sha != new_sha
    msg = (
        f"Updated Sidr ({old_short} -> {new_short})"
        if changed
        else f"Sidr is already at {new_short or target}"
    )
    return {
        "ok": True,
        "updated": changed,
        "oldSha": old_sha,
        "newSha": new_sha,
        "message": msg,
        "log": "\n\n".join(logs),
        "status": status,
    }


def rollback_update(stash_dirty: bool) -> dict[str, Any]:
    cached = load_cached_state()
    prev_sha = str(cached.get("lastUpdatePreviousSha") or "").strip()
    prev_branch = str(cached.get("lastUpdatePreviousBranch") or "").strip()
    if not prev_sha:
        return {"ok": False, "message": "No previous version recorded to roll back to.", "log": ""}

    local_info = get_local_git_info()
    if local_info.get("dirty") and not stash_dirty:
        return {
            "ok": False,
            "needsStash": True,
            "message": "Working tree has local changes; enable auto-stash before rolling back.",
            "log": "",
        }

    logs: list[str] = []
    if local_info.get("dirty") and stash_dirty:
        ts = datetime.now().strftime("%Y%m%d-%H%M%S")
        stash_res = run_git(["stash", "push", "-u", "-m", f"sidr-updater pre-rollback {ts}"], timeout=25)
        logs.append(f"$ git stash push -u\n{(stash_res.stdout + stash_res.stderr).strip()}")
        if stash_res.returncode != 0:
            return {"ok": False, "message": stash_res.stderr.strip(), "log": "\n\n".join(logs)}

    if prev_branch:
        co_res = run_git(["checkout", "-B", prev_branch, prev_sha], timeout=25)
        logs.append(f"$ git checkout -B {prev_branch} {prev_sha[:7]}\n{(co_res.stdout + co_res.stderr).strip()}")
    else:
        co_res = run_git(["checkout", "--detach", prev_sha], timeout=25)
        logs.append(f"$ git checkout --detach {prev_sha[:7]}\n{(co_res.stdout + co_res.stderr).strip()}")

    if co_res.returncode != 0:
        return {
            "ok": False,
            "message": f"Rollback failed: {(co_res.stderr or co_res.stdout).strip()}",
            "log": "\n\n".join(logs),
        }

    _refresh_executables()
    cached["lastUpdatePreviousSha"] = ""
    cached["lastUpdatePreviousBranch"] = ""
    save_cached_state(cached)
    status = build_status_payload(fetch_remote=False)
    return {
        "ok": True,
        "message": f"Rolled back cleanly to {prev_sha[:7]}",
        "log": "\n\n".join(logs),
        "status": status,
    }


def mark_notified_key(key: str) -> dict[str, Any]:
    cleaned = (key or "").strip()
    cached = load_cached_state()
    cached["lastNotifiedKey"] = cleaned
    save_cached_state(cached)
    return {"ok": True, "lastNotifiedKey": cleaned}


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Sidr GitHub Updater")
    sub = parser.add_subparsers(dest="cmd", required=True)

    sub.add_parser("status", help="Read local version and cached GitHub comparison")
    p_chk = sub.add_parser("check", help="Fetch GitHub commits and releases live")
    p_chk.add_argument("--mark-notified", action="store_true", help="Record updateKey as notified when an update is found")

    p_inst = sub.add_parser("install", help="Install an update from GitHub")
    p_inst.add_argument("--target", default="", help="Git ref/branch/tag to install (default: origin/<branch>)")
    p_inst.add_argument("--stash-dirty", action="store_true", help="Auto-stash local edits before updating")
    p_inst.add_argument("--sync-config", action="store_true", help="Run ./install.sh --config-only --yes after pulling")

    p_rb = sub.add_parser("rollback", help="Restore the previous commit recorded before last update")
    p_rb.add_argument("--stash-dirty", action="store_true", help="Auto-stash local edits before rolling back")

    p_mn = sub.add_parser("mark-notified", help="Record an update key so duplicate update notifications are suppressed")
    p_mn.add_argument("--key", required=True, help="Update key (e.g. sha:<hash> or tag:<tag>)")

    args = parser.parse_args(argv)

    if args.cmd == "status":
        res = build_status_payload(fetch_remote=False)
    elif args.cmd == "check":
        res = build_status_payload(fetch_remote=True)
        if getattr(args, "mark_notified", False) and res.get("updateAvailable") and res.get("updateKey"):
            mark_notified_key(str(res["updateKey"]))
    elif args.cmd == "install":
        res = install_update(args.target, args.stash_dirty, args.sync_config)
    elif args.cmd == "rollback":
        res = rollback_update(args.stash_dirty)
    elif args.cmd == "mark-notified":
        res = mark_notified_key(args.key)
    else:
        res = {"ok": False, "message": f"Unknown command: {args.cmd}"}

    print(json.dumps(res, ensure_ascii=False))
    return 0 if res.get("ok", False) else 1


if __name__ == "__main__":
    raise SystemExit(main())
