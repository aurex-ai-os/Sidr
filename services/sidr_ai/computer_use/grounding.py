"""Clean-room normalized coordinate grounding, snap-to-control & safety guards."""

from __future__ import annotations

import math
import re
from collections.abc import Sequence
from dataclasses import dataclass, field

# Hands-off window classes/titles (password vaults, OS auth prompts, polkit dialogs)
_HANDS_OFF_CLASSES: frozenset[str] = frozenset(
    {
        "keepassxc",
        "org.keepassxc.keepassxc",
        "bitwarden",
        "1password",
        "seahorse",
        "pinentry",
        "pinentry-gnome3",
        "pinentry-qt",
        "polkit-gnome-authentication-agent-1",
        "hyprpolkitagent",
        "lxqt-policykit-agent",
        "gcr-prompter",
    }
)
_HANDS_OFF_TITLE_RE = re.compile(
    r"\b(?:1password|bitwarden|keepass|unlock keyring|authentication required|master password)\b",
    re.I,
)

# High-risk button/action labels across EN, DE, FR, ES, PT, HI, JA, ZH
_RISKY_CLICK_RE = re.compile(
    r"(?:"
    r"\b(?:delete|remove|erase|destroy|format|wipe|uninstall|terminate|kill|"
    r"purchase|buy now|place order|confirm payment|pay now|checkout|"
    r"send money|transfer|publish|submit order|sign out|log out|"
    r"empty trash|permanently delete|factory reset)\b"
    r"|\b(?:löschen|entfernen|bezahlen|kaufen|abmelden|formatieren)\b"
    r"|\b(?:supprimer|effacer|payer|acheter|déconnecter|envoyer)\b"
    r"|\b(?:eliminar|borrar|pagar|comprar|enviar dinero|cerrar sesión)\b"
    r"|\b(?:apagar|excluir|pagar|comprar|sair)\b"
    r"|डिलीट|हटाएं|भुगतान|खरीदें"
    r"|削除|購入|支払い|送信|ログアウト"
    r"|删除|购买|付款|确认支付|注销"
    r")",
    re.I,
)


@dataclass(slots=True)
class UiControlNode:
    """Normalized [0..1000] accessible or OCR control bounding box."""

    id: str
    role: str
    name: str
    x: float  # [0..1000] left
    y: float  # [0..1000] top
    w: float  # [0..1000] width
    h: float  # [0..1000] height
    text: str = ""
    source: str = "atspi"  # "atspi" | "ocr" | "vision"
    sensitive: bool = False
    actions: list[str] = field(default_factory=list)

    def center_norm1000(self) -> tuple[float, float]:
        return (self.x + self.w * 0.5, self.y + self.h * 0.5)

    def to_dict(self) -> dict[str, object]:
        cx, cy = self.center_norm1000()
        return {
            "id": self.id,
            "role": self.role,
            "name": self.name,
            "text": self.text,
            "x": round(self.x, 1),
            "y": round(self.y, 1),
            "w": round(self.w, 1),
            "h": round(self.h, 1),
            "cx": round(cx, 1),
            "cy": round(cy, 1),
            "source": self.source,
            "sensitive": self.sensitive,
            "actions": list(self.actions),
        }


def scale_for_grounding(width: int, height: int, *, max_dim: int = 1568) -> tuple[int, int, float]:
    """Compute target image size capped at `max_dim` longest side and uniform scale factor."""
    w = max(1, int(width))
    h = max(1, int(height))
    longest = max(w, h)
    if longest <= max_dim:
        return (w, h, 1.0)
    scale = float(max_dim) / float(longest)
    return (max(1, int(round(w * scale))), max(1, int(round(h * scale))), scale)


def norm1000_to_px(
    x_norm: float,
    y_norm: float,
    *,
    win_x: int = 0,
    win_y: int = 0,
    win_w: int = 1920,
    win_h: int = 1080,
) -> tuple[int, int]:
    """Convert [0..1000] normalized coordinates into screen pixel coordinates."""
    cx = max(0.0, min(1000.0, float(x_norm))) / 1000.0
    cy = max(0.0, min(1000.0, float(y_norm))) / 1000.0
    px = int(round(win_x + cx * max(1, int(win_w))))
    py = int(round(win_y + cy * max(1, int(win_h))))
    return (px, py)


def px_to_norm1000(
    px: int,
    py: int,
    *,
    win_x: int = 0,
    win_y: int = 0,
    win_w: int = 1920,
    win_h: int = 1080,
) -> tuple[float, float]:
    """Convert screen pixel coordinates into clamped [0..1000] normalized coordinates."""
    nx = ((float(px) - float(win_x)) / max(1.0, float(win_w))) * 1000.0
    ny = ((float(py) - float(win_y)) / max(1.0, float(win_h))) * 1000.0
    return (round(max(0.0, min(1000.0, nx)), 2), round(max(0.0, min(1000.0, ny)), 2))


def _fuzzy_score(hint: str, candidate: str) -> float:
    h = hint.strip().lower()
    c = candidate.strip().lower()
    if not h or not c:
        return 0.0
    if h == c:
        return 1.0
    if h in c or c in h:
        return 0.85
    h_toks = set(re.findall(r"[a-z0-9]+", h))
    c_toks = set(re.findall(r"[a-z0-9]+", c))
    if not h_toks or not c_toks:
        return 0.0
    return len(h_toks & c_toks) / max(len(h_toks), len(c_toks))


def snap_to_control(
    x_norm: float,
    y_norm: float,
    controls: Sequence[UiControlNode],
    *,
    target_hint: str = "",
    radius_norm: float = 65.0,
) -> tuple[float, float, UiControlNode | None]:
    """Snap a [0..1000] click guess onto the best nearby UI control center."""
    best: UiControlNode | None = None
    best_score = -1.0
    for ctrl in controls:
        cx, cy = ctrl.center_norm1000()
        dist = math.hypot(cx - x_norm, cy - y_norm)
        inside = (
            ctrl.x <= x_norm <= ctrl.x + ctrl.w
            and ctrl.y <= y_norm <= ctrl.y + ctrl.h
        )
        if not inside and dist > radius_norm:
            continue
        label_str = f"{ctrl.name} {ctrl.text}".strip()
        fuzzy = _fuzzy_score(target_hint, label_str) if target_hint else 0.0
        dist_score = max(0.0, 1.0 - dist / max(1.0, radius_norm))
        score = dist_score + (0.6 if inside else 0.0) + fuzzy * 1.4
        if score > best_score:
            best_score = score
            best = ctrl
    if best is None:
        return (x_norm, y_norm, None)
    bx, by = best.center_norm1000()
    return (round(bx, 2), round(by, 2), best)


def rematch_control(
    hint: str,
    controls: Sequence[UiControlNode],
    *,
    role: str = "",
) -> UiControlNode | None:
    """Locate a UI control across screen refreshes using text + optional role affinity."""
    norm_role = role.strip().lower()
    best: UiControlNode | None = None
    best_score = 0.25  # Require meaningful text match
    for ctrl in controls:
        label = f"{ctrl.name} {ctrl.text}".strip()
        fscore = max(_fuzzy_score(hint, ctrl.name), _fuzzy_score(hint, label))
        if norm_role and norm_role in ctrl.role.lower():
            fscore += 0.15
        if fscore > best_score:
            best_score = fscore
            best = ctrl
    return best


def is_hands_off_window(window_class: str, window_title: str = "") -> bool:
    """Return True if target window is a password vault, keyring prompt, or OS auth dialog."""
    cls_low = (window_class or "").strip().lower()
    if cls_low in _HANDS_OFF_CLASSES:
        return True
    if any(tok in cls_low for tok in ("pinentry", "polkit", "keepass", "bitwarden", "1password")):
        return True
    return bool(_HANDS_OFF_TITLE_RE.search(window_title or ""))


def is_risky_click_label(label: str) -> bool:
    """Return True if a button/action label matches destructive or financial triggers."""
    return bool(_RISKY_CLICK_RE.search(label or ""))
