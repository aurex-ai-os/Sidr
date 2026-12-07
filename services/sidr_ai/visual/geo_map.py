"""Clean-room world geo projection (coarse public coastlines) & 2D geometry construction."""

from __future__ import annotations

import math
from dataclasses import dataclass, field

# Coarse simplified public geographic outlines (lat/lon vertices at ~5 deg precision)
# Pure public-domain geographic coordinate data (Natural Earth 110m / CIA WDB reference).
REGION_OUTLINES: dict[str, tuple[str, list[tuple[float, float]]]] = {
    "NA": (
        "North America",
        [
            (-168, 66), (-140, 70), (-95, 71), (-62, 52), (-75, 35),
            (-81, 25), (-97, 26), (-88, 15), (-78, 8), (-92, 14),
            (-105, 20), (-117, 32), (-125, 48), (-150, 60), (-168, 66),
        ],
    ),
    "SA": (
        "South America",
        [
            (-78, 9), (-62, 10), (-50, 1), (-35, -6), (-40, -22),
            (-53, -34), (-65, -42), (-68, -54), (-74, -46), (-71, -18),
            (-81, -5), (-78, 9),
        ],
    ),
    "EU": (
        "Europe",
        [
            (-9, 37), (-9, 43), (2, 51), (8, 55), (12, 66), (28, 70),
            (40, 66), (40, 46), (29, 41), (22, 37), (12, 44), (5, 43),
            (-5, 36), (-9, 37),
        ],
    ),
    "AF": (
        "Africa",
        [
            (-17, 15), (-6, 36), (11, 37), (32, 31), (43, 12), (51, 12),
            (40, -10), (33, -26), (20, -35), (15, -26), (12, -6), (5, 4),
            (-8, 5), (-17, 15),
        ],
    ),
    "AS": (
        "Asia",
        [
            (35, 41), (40, 66), (70, 72), (105, 76), (140, 70), (170, 66),
            (160, 54), (132, 42), (122, 30), (108, 12), (98, 2), (77, 8),
            (66, 24), (50, 30), (35, 31), (35, 41),
        ],
    ),
    "OC": (
        "Oceania",
        [
            (114, -22), (130, -12), (142, -11), (153, -27), (148, -38),
            (135, -34), (115, -34), (114, -22),
        ],
    ),
    "US": (
        "United States",
        [(-125, 48), (-67, 45), (-75, 35), (-81, 25), (-97, 26), (-117, 32), (-125, 48)],
    ),
    "IN": (
        "India",
        [(68, 24), (77, 35), (89, 27), (97, 28), (88, 22), (77, 8), (68, 24)],
    ),
    "JP": (
        "Japan",
        [(130, 31), (136, 35), (141, 41), (145, 44), (141, 38), (132, 33), (130, 31)],
    ),
    "GB": (
        "United Kingdom",
        [(-6, 50), (-5, 58), (0, 58), (2, 52), (-1, 50), (-6, 50)],
    ),
    "DE": (
        "Germany",
        [(6, 48), (6, 53), (9, 55), (14, 54), (15, 51), (12, 48), (6, 48)],
    ),
    "FR": (
        "France",
        [(-4, 48), (2, 51), (8, 49), (7, 43), (3, 42), (-2, 43), (-4, 48)],
    ),
    "BR": (
        "Brazil",
        [(-70, 2), (-50, 1), (-35, -6), (-41, -22), (-53, -33), (-60, -15), (-70, 2)],
    ),
    "CN": (
        "China",
        [(74, 39), (90, 48), (120, 52), (134, 48), (122, 31), (109, 20), (88, 28), (74, 39)],
    ),
}

REGION_CENTROIDS: dict[str, tuple[float, float]] = {
    code: (
        sum(pt[0] for pt in poly[:-1]) / max(1, len(poly) - 1),
        sum(pt[1] for pt in poly[:-1]) / max(1, len(poly) - 1),
    )
    for code, (_name, poly) in REGION_OUTLINES.items()
}


def project_lon_lat(
    lon: float,
    lat: float,
    *,
    bbox: tuple[float, float, float, float] = (-180.0, -60.0, 180.0, 82.0),
) -> tuple[float, float]:
    """Equirectangular projection clamped into normalized [0.0..1.0] canvas coords."""
    min_lon, min_lat, max_lon, max_lat = bbox
    lon_span = max(1e-6, max_lon - min_lon)
    lat_span = max(1e-6, max_lat - min_lat)
    nx = (lon - min_lon) / lon_span
    ny = 1.0 - (lat - min_lat) / lat_span
    return (round(max(0.0, min(1.0, nx)), 4), round(max(0.0, min(1.0, ny)), 4))


def project_base_map(
    highlights: list[str] | None = None,
    *,
    bbox: tuple[float, float, float, float] = (-180.0, -60.0, 180.0, 82.0),
) -> list[dict[str, object]]:
    """Project continent & highlighted country rings for canvas/SVG world map rendering."""
    hl_upper = {h.strip().upper() for h in (highlights or []) if h.strip()}
    continents = ("NA", "SA", "EU", "AF", "AS", "OC")
    draw_codes = list(continents) + [
        c for c in sorted(hl_upper) if c not in continents and c in REGION_OUTLINES
    ]
    layers: list[dict[str, object]] = []
    for code in draw_codes:
        name, poly = REGION_OUTLINES[code]
        pts = [list(project_lon_lat(lon, lat, bbox=bbox)) for lon, lat in poly]
        layers.append(
            {
                "code": code,
                "name": name,
                "highlighted": code in hl_upper,
                "points": pts,
            }
        )
    return layers


@dataclass(slots=True)
class GeometryPrimitive:
    """Normalized [0..1] geometric primitive."""

    kind: str  # "point" | "segment" | "polygon" | "circle" | "angle"
    coords: list[float] = field(default_factory=list)
    label: str = ""
    color_role: str = "accent"


def solve_triangle_sss(a: float, b: float, c: float) -> list[tuple[float, float]]:
    """Return 3 triangle vertices in local 2D space satisfying SSS edge lengths."""
    a, b, c = max(1e-4, float(a)), max(1e-4, float(b)), max(1e-4, float(c))
    # Ensure valid triangle inequality gently
    if c >= a + b:
        c = (a + b) * 0.95
    if a >= b + c:
        a = (b + c) * 0.95
    if b >= a + c:
        b = (a + c) * 0.95
    cos_a = max(-0.999, min(0.999, (b * b + c * c - a * a) / (2.0 * b * c)))
    sin_a = math.sqrt(max(0.0, 1.0 - cos_a * cos_a))
    return [(0.0, 0.0), (c, 0.0), (b * cos_a, -b * sin_a)]


def normalize_geometry_primitives(
    raw_shapes: list[dict[str, object]],
) -> list[GeometryPrimitive]:
    """Normalize arbitrary coordinate polygons/circles/triangles into [0.08..0.92]."""
    xs: list[float] = []
    ys: list[float] = []
    parsed: list[tuple[str, list[tuple[float, float]], float, str, str]] = []

    for item in raw_shapes:
        kind = str(item.get("kind") or "segment").lower()
        label = str(item.get("label") or "")
        role = str(item.get("color_role") or "accent")
        raw_pts = item.get("points")
        pts: list[tuple[float, float]] = []
        raw_rad = item.get("radius")
        radius = float(raw_rad) if isinstance(raw_rad, (int, float)) else 0.0

        raw_sides = item.get("sides")
        if kind == "triangle" and isinstance(raw_sides, (list, tuple)):
            sides = [float(s) for s in raw_sides[:3] if isinstance(s, (int, float))]
            if len(sides) == 3:
                pts = solve_triangle_sss(sides[0], sides[1], sides[2])
                kind = "polygon"
        elif isinstance(raw_pts, list):
            for p in raw_pts:
                if isinstance(p, (list, tuple)) and len(p) >= 2:
                    px, py = float(p[0]), float(p[1])
                    pts.append((px, py))

        for px, py in pts:
            xs.append(px - radius if kind == "circle" else px)
            xs.append(px + radius if kind == "circle" else px)
            ys.append(py - radius if kind == "circle" else py)
            ys.append(py + radius if kind == "circle" else py)
        parsed.append((kind, pts, radius, label, role))

    if not xs or not ys:
        return []
    min_x, max_x = min(xs), max(xs)
    min_y, max_y = min(ys), max(ys)
    span = max(1e-6, max_x - min_x, max_y - min_y)
    scale = 0.78 / span
    cx = 0.5 * (min_x + max_x)
    cy = 0.5 * (min_y + max_y)

    out: list[GeometryPrimitive] = []
    for kind, pts, radius, label, role in parsed:
        flat: list[float] = []
        for px, py in pts:
            flat.append(round(0.5 + (px - cx) * scale, 4))
            flat.append(round(0.5 + (py - cy) * scale, 4))
        if kind == "circle" and len(flat) >= 2:
            flat.append(round(max(0.02, radius * scale), 4))
        out.append(GeometryPrimitive(kind=kind, coords=flat, label=label, color_role=role))
    return out
