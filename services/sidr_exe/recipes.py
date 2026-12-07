"""Deterministic Microsoft & Adobe compatibility recipe matcher (zero AI/network)."""

from __future__ import annotations

import re
from dataclasses import asdict, dataclass, field
from pathlib import Path
from typing import Any


@dataclass(frozen=True, slots=True)
class AppRecipe:
    """Per-application Wine/DXVK/VKD3D compatibility profile."""

    id: str
    label: str
    arch: str = "win64"  # "win32" | "win64"
    windows_version: str = "win10"  # "win7" | "win10" | "win11"
    verbs: tuple[str, ...] = ()
    dxvk: bool | None = None
    vkd3d: bool = False
    dll_overrides: str = ""
    min_vram_mb: int = 0
    registry_tweaks: dict[str, dict[str, str]] = field(default_factory=dict)
    web_bridge_url: str = ""
    notes: str = ""

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)


ADOBE_CREATIVE_RECIPE = AppRecipe(
    id="adobe-creative",
    label="Adobe Creative Desktop",
    arch="win64",
    windows_version="win10",
    verbs=(
        "vcrun2022",
        "vcrun2013",
        "atmlib",
        "gdiplus",
        "msxml3",
        "msxml6",
        "corefonts",
        "d3dcompiler_47",
    ),
    dxvk=True,
    vkd3d=True,
    dll_overrides="msxml3,msxml6=n,b",
    min_vram_mb=2048,
    notes="Windows 10 build 19045 + DXVK/VKD3D + MSXML3/6 + ATMLib + 2048 MB GPU VRAM reporting",
)

ADOBE_ACROBAT_RECIPE = AppRecipe(
    id="adobe-acrobat",
    label="Adobe Acrobat / Reader",
    arch="win32",
    windows_version="win10",
    verbs=("vcrun2022", "msxml3", "atmlib", "gdiplus", "corefonts"),
    dxvk=False,
    vkd3d=False,
    dll_overrides="msxml3=n,b",
    registry_tweaks={
        "Software\\\\Adobe\\\\Adobe Acrobat\\\\DC\\\\Privileged": {
            "bProtectedMode": "dword:00000000",
        },
        "Software\\\\Adobe\\\\Acrobat Reader\\\\DC\\\\Privileged": {
            "bProtectedMode": "dword:00000000",
        },
    },
    notes="32-bit prefix + Protected Mode disabled inside isolated Sidr prefix",
)

MS_OFFICE_LEGACY_RECIPE = AppRecipe(
    id="ms-office-legacy",
    label="Microsoft Office (Win32)",
    arch="win32",
    windows_version="win7",
    verbs=("msxml6", "riched20", "gdiplus", "corefonts", "vcrun2022", "usp10"),
    dxvk=False,
    vkd3d=False,
    dll_overrides="msxml6,riched20=n,b",
    notes="32-bit Office compatibility prefix with MSXML6 + Riched20 + CoreFonts",
)

MS_WEBVIEW2_RECIPE = AppRecipe(
    id="ms-webview2",
    label="Edge WebView2 Desktop App",
    arch="win64",
    windows_version="win10",
    verbs=("vcrun2022", "webview2"),
    dxvk=True,
    vkd3d=False,
    notes="Windows 10 mode + VC++ 2022 + WebView2 runtime compatibility",
)

MS_365_WEB_BRIDGE_RECIPE = AppRecipe(
    id="ms-365-web-bridge",
    label="Microsoft 365 / Teams Web Bridge",
    arch="win64",
    windows_version="win10",
    verbs=("vcrun2022",),
    dxvk=False,
    vkd3d=False,
    web_bridge_url="https://www.microsoft365.com",
    notes="MS 365 Click-to-Run / New Teams installer stub; supports zero-RAM sidr-webapp bridge",
)

_ADOBE_CREATIVE_RE = re.compile(
    r"(photoshop|illustrator|lightroom|indesign|after[\s_-]*fx|after[\s_-]*effects|"
    r"premiere|creative[\s_-]*cloud|adobe[\s_-]*(?:setup|set-up|cc))",
    re.IGNORECASE,
)
_ADOBE_ACROBAT_RE = re.compile(
    r"(acrobat|acrord32|acroread|adobe[\s_-]*reader)",
    re.IGNORECASE,
)
_MS_365_RE = re.compile(
    r"(office[\s_-]*setup|msteams|teams[\s_-]*(?:setup|installer)|microsoft[\s_-]*365|"
    r"olk[\s_-]*setup|outlook[\s_-]*(?:new|setup)|onedrive[\s_-]*setup)",
    re.IGNORECASE,
)
_MS_OFFICE_RE = re.compile(
    r"(ms[\s_-]*office|microsoft[\s_-]*office|proplus|winword|excel|powerpnt|"
    r"onenote|visio|project|office[\s_-]*20(?:07|10|13|16|19))",
    re.IGNORECASE,
)

_WEB_BRIDGE_URLS: tuple[tuple[re.Pattern[str], str], ...] = (
    (re.compile(r"teams", re.I), "https://teams.microsoft.com"),
    (re.compile(r"(outlook|olk)", re.I), "https://outlook.office.com"),
    (re.compile(r"onedrive", re.I), "https://onedrive.live.com"),
    (re.compile(r"word|winword", re.I), "https://www.microsoft365.com/launch/word"),
    (re.compile(r"excel", re.I), "https://www.microsoft365.com/launch/excel"),
    (re.compile(r"powerp", re.I), "https://www.microsoft365.com/launch/powerpoint"),
    (re.compile(r"whatsapp", re.I), "https://web.whatsapp.com"),
)


def suggest_web_bridge_url(target: str | Path) -> str:
    """Return an official web-app fallback URL for online-only Store/MS365 stubs."""
    name = Path(target).name
    for pat, url in _WEB_BRIDGE_URLS:
        if pat.search(name):
            return url
    if _MS_365_RE.search(name):
        return "https://www.microsoft365.com"
    return ""


def match_app_recipe(
    target: str | Path,
    imports: list[str] | None = None,
) -> AppRecipe | None:
    """Match a deterministic compatibility recipe from executable path and PE imports."""
    p = Path(target)
    probe = f"{p.parent.name}/{p.name}"
    low_imports = {i.lower() for i in (imports or [])}

    if _ADOBE_ACROBAT_RE.search(probe):
        return ADOBE_ACROBAT_RECIPE
    if _ADOBE_CREATIVE_RE.search(probe):
        return ADOBE_CREATIVE_RECIPE
    if _MS_365_RE.search(probe):
        url = suggest_web_bridge_url(p) or MS_365_WEB_BRIDGE_RECIPE.web_bridge_url
        return AppRecipe(
            id=MS_365_WEB_BRIDGE_RECIPE.id,
            label=MS_365_WEB_BRIDGE_RECIPE.label,
            arch=MS_365_WEB_BRIDGE_RECIPE.arch,
            windows_version=MS_365_WEB_BRIDGE_RECIPE.windows_version,
            verbs=MS_365_WEB_BRIDGE_RECIPE.verbs,
            dxvk=MS_365_WEB_BRIDGE_RECIPE.dxvk,
            vkd3d=MS_365_WEB_BRIDGE_RECIPE.vkd3d,
            web_bridge_url=url,
            notes=MS_365_WEB_BRIDGE_RECIPE.notes,
        )
    if _MS_OFFICE_RE.search(probe):
        return MS_OFFICE_LEGACY_RECIPE
    if "webview2loader.dll" in low_imports or "webview2" in probe.lower():
        return MS_WEBVIEW2_RECIPE
    return None
