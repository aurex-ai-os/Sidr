"""Clean-room AT-SPI2 UI tree enumerator with Tesseract TSV OCR fallback."""

from __future__ import annotations

import shutil
import subprocess
from typing import Any

from .grounding import UiControlNode

_INTERACTIVE_ROLES: frozenset[str] = frozenset(
    {
        "push button",
        "toggle button",
        "check box",
        "radio button",
        "text",
        "entry",
        "password text",
        "menu item",
        "check menu item",
        "radio menu item",
        "page tab",
        "link",
        "combo box",
        "spin button",
        "slider",
        "switch",
    }
)


def _walk_atspi_node(
    acc: Any,
    *,
    win_x: int,
    win_y: int,
    win_w: int,
    win_h: int,
    out: list[UiControlNode],
    depth: int,
    max_depth: int,
    max_nodes: int,
) -> None:
    if acc is None or depth > max_depth or len(out) >= max_nodes:
        return
    try:
        role_name = str(acc.get_role_name() or "").lower()
    except Exception:
        role_name = ""
    try:
        name = str(acc.get_name() or "").strip()
    except Exception:
        name = ""

    if role_name in _INTERACTIVE_ROLES or (name and role_name in ("label", "list item")):
        try:
            comp = acc.get_component_iface()
            if comp is not None:
                from gi.repository import Atspi  # type: ignore[import-untyped]

                ext = comp.get_extents(Atspi.CoordType.SCREEN)
                if ext.width > 1 and ext.height > 1:
                    nx = max(0.0, min(1000.0, ((ext.x - win_x) / max(1, win_w)) * 1000.0))
                    ny = max(0.0, min(1000.0, ((ext.y - win_y) / max(1, win_h)) * 1000.0))
                    nw = max(1.0, min(1000.0 - nx, (ext.width / max(1, win_w)) * 1000.0))
                    nh = max(1.0, min(1000.0 - ny, (ext.height / max(1, win_h)) * 1000.0))
                    actions: list[str] = []
                    act_iface = acc.get_action_iface()
                    if act_iface is not None:
                        for ai in range(min(4, act_iface.get_n_actions())):
                            aname = str(act_iface.get_action_name(ai) or "")
                            if aname:
                                actions.append(aname)
                    out.append(
                        UiControlNode(
                            id=f"atspi-{len(out) + 1}",
                            role=role_name or "unknown",
                            name=name[:120],
                            x=round(nx, 1),
                            y=round(ny, 1),
                            w=round(nw, 1),
                            h=round(nh, 1),
                            sensitive=(role_name == "password text"),
                            source="atspi",
                            actions=actions,
                        )
                    )
        except Exception:
            pass

    try:
        child_cnt = int(acc.get_child_count())
    except Exception:
        child_cnt = 0
    for idx in range(min(child_cnt, 64)):
        if len(out) >= max_nodes:
            break
        try:
            child = acc.get_child_at_index(idx)
        except Exception:
            child = None
        _walk_atspi_node(
            child,
            win_x=win_x,
            win_y=win_y,
            win_w=win_w,
            win_h=win_h,
            out=out,
            depth=depth + 1,
            max_depth=max_depth,
            max_nodes=max_nodes,
        )


def query_atspi_controls(
    *,
    app_hint: str = "",
    win_x: int = 0,
    win_y: int = 0,
    win_w: int = 1920,
    win_h: int = 1080,
    max_depth: int = 10,
    max_nodes: int = 150,
    atspi_mod: Any = None,
) -> list[UiControlNode]:
    """Enumerate normalized [0..1000] accessible controls via AT-SPI2 safely."""
    mod = atspi_mod
    if mod is None:
        try:
            import gi  # type: ignore[import-untyped]

            gi.require_version("Atspi", "2.0")
            from gi.repository import Atspi as _Atspi

            mod = _Atspi
        except Exception:
            return []

    try:
        desktop = mod.get_desktop(0)
    except Exception:
        return []
    if desktop is None:
        return []

    hint_low = app_hint.strip().lower()
    out: list[UiControlNode] = []
    try:
        n_apps = int(desktop.get_child_count())
    except Exception:
        n_apps = 0

    for i in range(n_apps):
        if len(out) >= max_nodes:
            break
        try:
            app = desktop.get_child_at_index(i)
            app_name = str(app.get_name() or "").lower()
        except Exception:
            continue
        if hint_low and hint_low not in app_name:
            continue
        _walk_atspi_node(
            app,
            win_x=win_x,
            win_y=win_y,
            win_w=win_w,
            win_h=win_h,
            out=out,
            depth=0,
            max_depth=max_depth,
            max_nodes=max_nodes,
        )
    return out


def extract_ocr_tsv_controls(
    tsv_text: str,
    *,
    img_w: int,
    img_h: int,
    min_conf: float = 45.0,
) -> list[UiControlNode]:
    """Parse `tesseract ... tsv` output lines into normalized [0..1000] `UiControlNode`s."""
    controls: list[UiControlNode] = []
    w = max(1, int(img_w))
    h = max(1, int(img_h))
    for line in (tsv_text or "").splitlines()[1:]:
        cols = line.split("\t")
        if len(cols) < 12:
            continue
        txt = cols[11].strip()
        if not txt:
            continue
        try:
            conf = float(cols[10])
            bx, by, bw, bh = float(cols[6]), float(cols[7]), float(cols[8]), float(cols[9])
        except ValueError:
            continue
        if conf < min_conf or bw <= 0 or bh <= 0:
            continue
        controls.append(
            UiControlNode(
                id=f"ocr-{len(controls) + 1}",
                role="ocr_text",
                name=txt[:120],
                text=txt[:120],
                x=round(max(0.0, min(1000.0, (bx / w) * 1000.0)), 1),
                y=round(max(0.0, min(1000.0, (by / h) * 1000.0)), 1),
                w=round(max(1.0, min(1000.0, (bw / w) * 1000.0)), 1),
                h=round(max(1.0, min(1000.0, (bh / h) * 1000.0)), 1),
                source="ocr",
            )
        )
    return controls


def ocr_tsv_fallback(
    image_path: str, *, img_w: int = 1920, img_h: int = 1080
) -> list[UiControlNode]:
    """Run local `tesseract` TSV mode on an image to supply grounding controls."""
    tess = shutil.which("tesseract")
    if not tess:
        return []
    try:
        proc = subprocess.run(
            [tess, image_path, "stdout", "tsv"],
            capture_output=True,
            text=True,
            timeout=6.0,
            check=False,
        )
        if proc.returncode != 0:
            return []
        return extract_ocr_tsv_controls(proc.stdout, img_w=img_w, img_h=img_h)
    except Exception:
        return []
