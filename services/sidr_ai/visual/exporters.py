"""Deterministic Markdown and theme-aware standalone SVG exporters (zero external deps)."""

from __future__ import annotations

from collections.abc import Sequence
from dataclasses import dataclass
from xml.sax.saxutils import escape as xml_escape

from .schemas import (
    AnnotationVisual,
    CardVisual,
    ChartVisual,
    ChecklistVisual,
    ClipVisual,
    CodePreviewVisual,
    DiagramVisual,
    FlowVisual,
    GeometryVisual,
    LegendVisual,
    MapVisual,
    MathVisual,
    MindmapVisual,
    Model3DVisual,
    MoleculeVisual,
    NoteVisual,
    PhotoVisual,
    QuizVisual,
    SourcesVisual,
    TableVisual,
    TicketVisual,
    TimelineVisual,
    VisualBlock,
    VisualPayload,
)


@dataclass(frozen=True, slots=True)
class _SvgPalette:
    bg: str
    card_bg: str
    card_alt: str
    border: str
    text: str
    subtext: str
    accent: str
    accent_soft: str
    good: str
    warn: str
    critical: str
    grid: str


_DARK_PALETTE = _SvgPalette(
    bg="#0B0C0E",
    card_bg="#141518",
    card_alt="#1C1E24",
    border="#2B2E38",
    text="#F5F6F8",
    subtext="#9EA4AE",
    accent="#A78BFA",
    accent_soft="#2A2246",
    good="#34D399",
    warn="#F5A524",
    critical="#F87171",
    grid="#252832",
)

_LIGHT_PALETTE = _SvgPalette(
    bg="#F6F7FA",
    card_bg="#FFFFFF",
    card_alt="#EFF2F7",
    border="#D6DCE6",
    text="#111827",
    subtext="#4B5563",
    accent="#6D28D9",
    accent_soft="#EDE9FE",
    good="#059669",
    warn="#D97706",
    critical="#DC2626",
    grid="#E5E7EB",
)


def _status_color(status: str, pal: _SvgPalette) -> str:
    norm = status.strip().lower()
    if norm in ("good", "done", "completed"):
        return pal.good
    if norm in ("warn", "warning", "in_progress", "active"):
        return pal.warn
    if norm in ("critical", "failed", "blocked", "error"):
        return pal.critical
    return pal.accent


def _esc_md_cell(val: str) -> str:
    return val.replace("|", "\\|").replace("\n", " ").strip()


def _truncate(text: str, max_len: int) -> str:
    clean = " ".join(text.split())
    if len(clean) <= max_len:
        return clean
    return clean[: max(1, max_len - 1)] + "…"


def export_block_markdown(block: VisualBlock) -> str:
    """Render a single `VisualBlock` deterministically to clean Markdown."""
    lines: list[str] = [f"### {block.title}"]

    if isinstance(block, CardVisual):
        if block.subtitle:
            lines.append(f"*{block.subtitle}*")
        if block.metrics:
            lines.append("")
            for m in block.metrics:
                unit_suffix = f" {m.unit}" if m.unit else ""
                lines.append(f"- **{m.label}**: `{m.value}{unit_suffix}` ({m.status})")
        if block.body:
            lines.append("")
            lines.append(block.body)
        if block.tags:
            lines.append("")
            lines.append("Tags: " + ", ".join(f"`{t}`" for t in block.tags))
        return "\n".join(lines)

    if isinstance(block, TableVisual):
        if block.caption:
            lines.append(f"*{block.caption}*")
        lines.append("")
        lines.append("| " + " | ".join(_esc_md_cell(c) for c in block.columns) + " |")
        lines.append("| " + " | ".join("---" for _ in block.columns) + " |")
        for row in block.rows:
            lines.append("| " + " | ".join(_esc_md_cell(cell) for cell in row) + " |")
        return "\n".join(lines)

    if isinstance(block, ChecklistVisual):
        lines.append("")
        for item in block.items:
            mark = "x" if item.checked or item.status == "done" else " "
            detail = f" — {item.detail}" if item.detail else ""
            lines.append(f"- [{mark}] **{item.label}** (`{item.status}`){detail}")
        return "\n".join(lines)

    if isinstance(block, ChartVisual):
        if block.series_label or block.unit:
            unit_p = f"({block.unit})" if block.unit else ""
            meta = " ".join(p for p in (block.series_label, unit_p) if p)
            lines.append(f"*{meta}* ({block.chart_type})")
        lines.append("")
        unit_s = f" {block.unit}" if block.unit else ""
        for pt in block.points:
            lines.append(f"- **{pt.label}**: {pt.value:g}{unit_s} [{pt.status}]")
        return "\n".join(lines)

    if isinstance(block, DiagramVisual):
        lines.append(f"*Diagram ({block.diagram_type})*")
        lines.append("")
        for node in block.nodes:
            ts_part = f" @ {node.timestamp}" if node.timestamp else ""
            role_part = f" [{node.role}]" if node.role else ""
            lines.append(f"- `{node.id}` **{node.label}**{role_part}{ts_part} ({node.status})")
        if block.edges:
            lines.append("")
            for edge in block.edges:
                lbl = f" ({edge.label})" if edge.label else ""
                lines.append(f"- `{edge.source}` -> `{edge.target}`{lbl}")
        return "\n".join(lines)

    if isinstance(block, CodePreviewVisual):
        if block.file_path:
            lines.append(f"File: `{block.file_path}` (from line {block.start_line})")
        lines.append("")
        lines.append(f"```{block.language or 'text'}")
        lines.append(block.code.rstrip("\n"))
        lines.append("```")
        return "\n".join(lines)

    if isinstance(block, AnnotationVisual):
        lines.append(
            f"Canvas `{block.image_width}x{block.image_height}`"
            + (f" ({block.image_path})" if block.image_path else "")
        )
        if block.regions:
            lines.append("")
            lines.append("| # | Label | Box (x, y, w, h) | Severity | Note |")
            lines.append("| --- | --- | --- | --- | --- |")
            for idx, reg in enumerate(block.regions, start=1):
                box = f"({reg.x:.2f}, {reg.y:.2f}, {reg.width:.2f}, {reg.height:.2f})"
                lines.append(
                    f"| {idx} | {_esc_md_cell(reg.label)} | {box} | {reg.severity} | "
                    f"{_esc_md_cell(reg.note)} |"
                )
        return "\n".join(lines)

    if isinstance(block, NoteVisual):
        lines.append(f"> [{block.tone.upper()}] {block.body}")
        if block.tags:
            lines.append("")
            lines.append("Tags: " + ", ".join(f"`{t}`" for t in block.tags))
        return "\n".join(lines)

    if isinstance(block, MindmapVisual):
        for n in block.nodes:
            indent = "  " * min(6, n.depth)
            note = f" — {n.note}" if n.note else ""
            lines.append(f"{indent}- **{n.label}** (`{n.id}`){note}")
        return "\n".join(lines)

    if isinstance(block, ClipVisual):
        meta = " · ".join(p for p in (block.source_app, block.timestamp) if p)
        if meta:
            lines.append(f"*{meta}*")
        lines.append(f"\n> {block.excerpt}")
        return "\n".join(lines)

    if isinstance(block, SourcesVisual):
        lines.append("")
        for idx, it in enumerate(block.items, start=1):
            dom = f" ({it.domain})" if it.domain else ""
            fresh = f" [{it.freshness}]" if it.freshness else ""
            link = f"[{it.title}]({it.url})" if it.url else it.title
            lines.append(f"{idx}. {link}{dom}{fresh}" + (f" — {it.snippet}" if it.snippet else ""))
        return "\n".join(lines)

    if isinstance(block, PhotoVisual):
        lines.append(f"Image: `{block.image_path}`")
        if block.caption:
            lines.append(f"*{block.caption}*")
        return "\n".join(lines)

    if isinstance(block, LegendVisual):
        lines.append("")
        for lg in block.items:
            desc = f" — {lg.description}" if lg.description else ""
            lines.append(f"- `{lg.color_role}` **{lg.label}**{desc}")
        return "\n".join(lines)

    if isinstance(block, TimelineVisual):
        lines.append("")
        for ev in block.events:
            det = f" — {ev.detail}" if ev.detail else ""
            lines.append(f"- **{ev.date}** · {ev.title} (`{ev.status}`){det}")
        return "\n".join(lines)

    if isinstance(block, MoleculeVisual):
        lines.append(
            f"Formula: `{block.formula or 'n/a'}` | SMILES: `{block.smiles or 'custom'}` "
            f"({len(block.atoms)} atoms, {len(block.bonds)} bonds)"
        )
        return "\n".join(lines)

    if isinstance(block, Model3DVisual):
        lines.append(
            f"3D Scene ({len(block.parts)} parts, yaw={block.yaw_deg:.0f}, "
            f"pitch={block.pitch_deg:.0f})"
        )
        for p in block.parts[:10]:
            lbl = p.label or p.shape
            lines.append(f"- `{p.shape}` **{lbl}** @ {p.position}")
        return "\n".join(lines)

    if isinstance(block, FlowVisual):
        lines.append(f"*Flow ({block.direction})*")
        for fn in block.nodes:
            lines.append(f"- `{fn.id}` [{fn.shape}] **{fn.label}** ({fn.status})")
        for e in block.edges:
            lbl = f" ({e.label})" if e.label else ""
            lines.append(f"- `{e.source}` -> `{e.target}`{lbl}")
        return "\n".join(lines)

    if isinstance(block, MathVisual):
        lines.append(f"$${block.latex}$$")
        if block.unicode_preview:
            lines.append(f"Preview: `{block.unicode_preview}`")
        for st in block.steps:
            lines.append(f"- {st}")
        return "\n".join(lines)

    if isinstance(block, GeometryVisual):
        for sh in block.shapes:
            lines.append(f"- `{sh.kind}` {sh.label or ''} ({len(sh.points)} pts)")
        return "\n".join(lines)

    if isinstance(block, MapVisual):
        if block.highlights:
            lines.append("Highlighted: " + ", ".join(block.highlights))
        for pin in block.pins:
            lines.append(f"- **{pin.label}** ({pin.lat:.2f}, {pin.lon:.2f})")
        return "\n".join(lines)

    if isinstance(block, QuizVisual):
        for idx, q in enumerate(block.questions, start=1):
            lines.append(f"\n**Q{idx}. {q.prompt}**")
            for oidx, opt in enumerate(q.options):
                tag = "*" if oidx == q.answer_index else " "
                lines.append(f"- [{tag}] {opt}")
        return "\n".join(lines)

    if isinstance(block, TicketVisual):
        lines.append(f"Ticket `{block.ticket_id}` ({block.status})")
        for f in block.fields:
            lines.append(f"- **{f.label}**: {f.value}")
        if block.code:
            lines.append(f"Code: `{block.code}`")
        return "\n".join(lines)

    # MedalVisual
    score_part = f" · Score: {block.score}" if block.score else ""
    lines.append(f"Tier: **{block.tier.upper()}**{score_part}")
    if block.recipient:
        lines.append(f"Recipient: {block.recipient}")
    if block.criteria:
        lines.append(block.criteria)
    return "\n".join(lines)


def build_fallback_markdown(
    title: str,
    summary: str,
    blocks: Sequence[VisualBlock],
) -> str:
    """Build complete accessible Markdown fallback for a title, summary, and visual blocks."""
    parts: list[str] = [f"## {title}"]
    if summary.strip():
        parts.append(summary.strip())
    for blk in blocks:
        parts.append(export_block_markdown(blk))
    return "\n\n".join(parts)


def export_visual_markdown(payload: VisualPayload) -> str:
    """Export a validated `VisualPayload` deterministically to clean Markdown."""
    return build_fallback_markdown(payload.title, payload.summary, payload.blocks)


def _svg_card_frame(
    title: str, x: int, y: int, w: int, h: int, pal: _SvgPalette
) -> list[str]:
    safe_title = xml_escape(title)
    return [
        f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="10" '
        f'fill="{pal.card_bg}" stroke="{pal.border}" stroke-width="1"/>',
        f'<text x="{x + 14}" y="{y + 24}" fill="{pal.text}" '
        f'font-family="sans-serif" font-size="14" font-weight="600">{safe_title}</text>',
    ]


def _render_card_svg(
    block: CardVisual, x: int, y: int, w: int, pal: _SvgPalette
) -> tuple[str, int]:
    metrics = block.metrics[:6]
    cols = max(1, min(3, len(metrics))) if metrics else 1
    rows = (len(metrics) + cols - 1) // cols if metrics else 0
    body_lines = 1 if block.body else 0
    sub_h = 18 if block.subtitle else 0
    h = 46 + sub_h + rows * 52 + body_lines * 24 + 12

    elems = _svg_card_frame(block.title, x, y, w, h, pal)
    cy = y + 40
    if block.subtitle:
        sub_txt = xml_escape(_truncate(block.subtitle, 85))
        elems.append(
            f'<text x="{x + 14}" y="{cy}" fill="{pal.subtext}" '
            f'font-family="sans-serif" font-size="11">{sub_txt}</text>'
        )
        cy += sub_h

    if metrics:
        tile_gap = 8
        tile_w = (w - 28 - tile_gap * (cols - 1)) // cols
        for idx, m in enumerate(metrics):
            r = idx // cols
            c = idx % cols
            tx = x + 14 + c * (tile_w + tile_gap)
            ty = cy + r * 52
            st_col = _status_color(m.status, pal)
            val_txt = f"{m.value}{' ' + m.unit if m.unit else ''}"
            lbl_esc = xml_escape(_truncate(m.label, 24))
            val_esc = xml_escape(_truncate(val_txt, 26))
            elems.append(
                f'<rect x="{tx}" y="{ty}" width="{tile_w}" height="44" rx="7" '
                f'fill="{pal.card_alt}" stroke="{pal.border}" stroke-width="1"/>'
            )
            elems.append(f'<circle cx="{tx + 12}" cy="{ty + 15}" r="3.5" fill="{st_col}"/>')
            elems.append(
                f'<text x="{tx + 22}" y="{ty + 18}" fill="{pal.subtext}" '
                f'font-family="sans-serif" font-size="10">{lbl_esc}</text>'
            )
            elems.append(
                f'<text x="{tx + 12}" y="{ty + 35}" fill="{pal.text}" '
                f'font-family="monospace" font-size="12" font-weight="600">{val_esc}</text>'
            )
        cy += rows * 52

    if block.body:
        body_esc = xml_escape(_truncate(block.body, 96))
        elems.append(
            f'<text x="{x + 14}" y="{cy + 14}" fill="{pal.subtext}" '
            f'font-family="sans-serif" font-size="11">{body_esc}</text>'
        )
    return ("\n  ".join(elems), h)


def _render_table_svg(
    block: TableVisual, x: int, y: int, w: int, pal: _SvgPalette
) -> tuple[str, int]:
    shown_rows = block.rows[:12]
    row_h = 26
    header_y = y + 36
    h = 40 + (1 + len(shown_rows)) * row_h + 10
    col_n = len(block.columns)
    col_w = (w - 28) // col_n

    elems = _svg_card_frame(block.title, x, y, w, h, pal)
    elems.append(
        f'<rect x="{x + 14}" y="{header_y}" width="{w - 28}" '
        f'height="{row_h}" rx="4" fill="{pal.accent_soft}"/>'
    )
    max_chars = max(8, col_w // 7)
    for c_idx, col in enumerate(block.columns):
        cx = x + 20 + c_idx * col_w
        elems.append(
            f'<text x="{cx}" y="{header_y + 17}" fill="{pal.text}" '
            f'font-family="sans-serif" font-size="11" font-weight="600">'
            f"{xml_escape(_truncate(col, max_chars))}</text>"
        )

    for r_idx, row in enumerate(shown_rows):
        ry = header_y + (r_idx + 1) * row_h
        if r_idx % 2 == 1:
            elems.append(
                f'<rect x="{x + 14}" y="{ry}" width="{w - 28}" '
                f'height="{row_h}" fill="{pal.card_alt}"/>'
            )
        for c_idx, cell in enumerate(row):
            cx = x + 20 + c_idx * col_w
            elems.append(
                f'<text x="{cx}" y="{ry + 17}" fill="{pal.subtext}" '
                f'font-family="sans-serif" font-size="11">'
                f"{xml_escape(_truncate(cell, max_chars))}</text>"
            )
    return ("\n  ".join(elems), h)


def _render_checklist_svg(
    block: ChecklistVisual, x: int, y: int, w: int, pal: _SvgPalette
) -> tuple[str, int]:
    shown = block.items[:14]
    row_h = 24
    h = 44 + len(shown) * row_h + 8
    elems = _svg_card_frame(block.title, x, y, w, h, pal)
    for idx, item in enumerate(shown):
        iy = y + 40 + idx * row_h
        done = item.checked or item.status == "done"
        st_col = _status_color(item.status, pal)
        fill_box = st_col if done else "none"
        elems.append(
            f'<rect x="{x + 16}" y="{iy}" width="13" height="13" rx="3" '
            f'fill="{fill_box}" stroke="{st_col}" stroke-width="1.5"/>'
        )
        if done:
            elems.append(
                f'<path d="M {x + 19} {iy + 7} L {x + 22} {iy + 10} L {x + 26} {iy + 4}" '
                f'fill="none" stroke="{pal.bg}" stroke-width="1.6" stroke-linecap="round"/>'
            )
        lbl = f"{item.label}" + (f" ({item.detail})" if item.detail else "")
        elems.append(
            f'<text x="{x + 36}" y="{iy + 11}" fill="{pal.text if done else pal.subtext}" '
            f'font-family="sans-serif" font-size="11">{xml_escape(_truncate(lbl, 82))}</text>'
        )
    return ("\n  ".join(elems), h)


def _render_chart_svg(
    block: ChartVisual, x: int, y: int, w: int, pal: _SvgPalette
) -> tuple[str, int]:
    pts = block.points[:24]
    chart_h = 150
    h = 54 + chart_h + 26
    pad_l = 44
    pad_r = 20
    plot_x = x + pad_l
    plot_y = y + 44
    plot_w = max(80, w - pad_l - pad_r)
    plot_h = chart_h - 14

    values = [p.value for p in pts]
    v_min = min(0.0, min(values))
    v_max = max(values)
    span = max(1e-6, v_max - v_min)

    elems = _svg_card_frame(block.title, x, y, w, h, pal)
    if block.series_label or block.unit:
        sub = f"{block.series_label} {('(' + block.unit + ')') if block.unit else ''}".strip()
        elems.append(
            f'<text x="{x + w - 14}" y="{y + 24}" text-anchor="end" fill="{pal.subtext}" '
            f'font-family="sans-serif" font-size="11">{xml_escape(sub)}</text>'
        )

    for step in range(4):
        gy = plot_y + int(plot_h * step / 3)
        g_val = v_max - span * step / 3
        elems.append(
            f'<line x1="{plot_x}" y1="{gy}" x2="{plot_x + plot_w}" y2="{gy}" '
            f'stroke="{pal.grid}" stroke-width="1"/>'
        )
        elems.append(
            f'<text x="{plot_x - 6}" y="{gy + 4}" text-anchor="end" fill="{pal.subtext}" '
            f'font-family="monospace" font-size="9">{g_val:g}</text>'
        )

    n = len(pts)
    if block.chart_type == "bar":
        slot = plot_w / max(1, n)
        bar_w = max(6.0, min(42.0, slot * 0.65))
        zero_y = plot_y + plot_h - int(((0.0 - v_min) / span) * plot_h)
        for idx, pt in enumerate(pts):
            bx = plot_x + idx * slot + (slot - bar_w) / 2
            val_y = plot_y + plot_h - int(((pt.value - v_min) / span) * plot_h)
            top_y = min(val_y, zero_y)
            bh = max(2, abs(zero_y - val_y))
            col = _status_color(pt.status, pal)
            elems.append(
                f'<rect x="{bx:.1f}" y="{top_y}" width="{bar_w:.1f}" '
                f'height="{bh}" rx="3" fill="{col}"/>'
            )
            elems.append(
                f'<text x="{bx + bar_w / 2:.1f}" y="{plot_y + plot_h + 15}" '
                f'text-anchor="middle" fill="{pal.subtext}" font-family="sans-serif" '
                f'font-size="9">{xml_escape(_truncate(pt.label, 10))}</text>'
            )
    else:
        coords: list[tuple[float, float, str, str]] = []
        for idx, pt in enumerate(pts):
            px = plot_x + (idx / max(1, n - 1)) * plot_w if n > 1 else plot_x + plot_w / 2
            py = plot_y + plot_h - ((pt.value - v_min) / span) * plot_h
            coords.append((px, py, pt.label, _status_color(pt.status, pal)))
        pts_attr = " ".join(f"{px:.1f},{py:.1f}" for px, py, _, _ in coords)
        elems.append(
            f'<polyline fill="none" stroke="{pal.accent}" stroke-width="2.2" points="{pts_attr}"/>'
        )
        for px, py, lbl, col in coords:
            elems.append(f'<circle cx="{px:.1f}" cy="{py:.1f}" r="3.5" fill="{col}"/>')
            elems.append(
                f'<text x="{px:.1f}" y="{plot_y + plot_h + 15}" text-anchor="middle" '
                f'fill="{pal.subtext}" font-family="sans-serif" font-size="9">'
                f"{xml_escape(_truncate(lbl, 9))}</text>"
            )
    return ("\n  ".join(elems), h)


def _render_diagram_svg(
    block: DiagramVisual, x: int, y: int, w: int, pal: _SvgPalette
) -> tuple[str, int]:
    nodes = block.nodes[:12]
    cols = min(3, len(nodes)) if block.diagram_type != "timeline" else 1
    if block.diagram_type == "timeline":
        row_h = 46
        h = 48 + len(nodes) * row_h + 10
        elems = _svg_card_frame(block.title, x, y, w, h, pal)
        end_y = y + 52 + (len(nodes) - 1) * row_h
        elems.append(
            f'<line x1="{x + 28}" y1="{y + 52}" x2="{x + 28}" y2="{end_y}" '
            f'stroke="{pal.border}" stroke-width="2"/>'
        )
        for idx, node in enumerate(nodes):
            ny = y + 52 + idx * row_h
            col = _status_color(node.status, pal)
            elems.append(
                f'<circle cx="{x + 28}" cy="{ny}" r="6" fill="{col}" '
                f'stroke="{pal.card_bg}" stroke-width="2"/>'
            )
            elems.append(
                f'<rect x="{x + 44}" y="{ny - 16}" width="{w - 58}" height="32" rx="6" '
                f'fill="{pal.card_alt}" stroke="{pal.border}" stroke-width="1"/>'
            )
            title_s = f"{node.label}" + (f" [{node.role}]" if node.role else "")
            elems.append(
                f'<text x="{x + 54}" y="{ny + 4}" fill="{pal.text}" font-family="sans-serif" '
                f'font-size="11">{xml_escape(_truncate(title_s, 64))}</text>'
            )
            if node.timestamp:
                elems.append(
                    f'<text x="{x + w - 22}" y="{ny + 4}" text-anchor="end" fill="{pal.subtext}" '
                    f'font-family="monospace" font-size="10">{xml_escape(node.timestamp)}</text>'
                )
        return ("\n  ".join(elems), h)

    rows = (len(nodes) + cols - 1) // cols
    cell_w = (w - 28 - 28 * max(0, cols - 1)) // max(1, cols)
    box_h = 44
    row_gap = 28
    h = 48 + rows * (box_h + row_gap)
    elems = _svg_card_frame(block.title, x, y, w, h, pal)
    centers: dict[str, tuple[int, int]] = {}
    for idx, node in enumerate(nodes):
        r = idx // cols
        c = idx % cols
        nx = x + 14 + c * (cell_w + 28)
        ny = y + 40 + r * (box_h + row_gap)
        centers[node.id] = (nx + cell_w // 2, ny + box_h // 2)

    for edge in block.edges:
        if edge.source in centers and edge.target in centers:
            x1, y1 = centers[edge.source]
            x2, y2 = centers[edge.target]
            elems.append(
                f'<line x1="{x1}" y1="{y1}" x2="{x2}" y2="{y2}" '
                f'stroke="{pal.accent}" stroke-width="1.6" marker-end="url(#sidrArrow)"/>'
            )

    for idx, node in enumerate(nodes):
        r = idx // cols
        c = idx % cols
        nx = x + 14 + c * (cell_w + 28)
        ny = y + 40 + r * (box_h + row_gap)
        col = _status_color(node.status, pal)
        cx_mid = nx + cell_w // 2
        elems.append(
            f'<rect x="{nx}" y="{ny}" width="{cell_w}" height="{box_h}" rx="8" '
            f'fill="{pal.card_alt}" stroke="{col}" stroke-width="1.4"/>'
        )
        elems.append(
            f'<text x="{cx_mid}" y="{ny + 20}" text-anchor="middle" fill="{pal.text}" '
            f'font-family="sans-serif" font-size="11" font-weight="600">'
            f"{xml_escape(_truncate(node.label, 24))}</text>"
        )
        if node.role:
            elems.append(
                f'<text x="{cx_mid}" y="{ny + 35}" text-anchor="middle" fill="{pal.subtext}" '
                f'font-family="monospace" font-size="9">'
                f"{xml_escape(_truncate(node.role, 24))}</text>"
            )
    return ("\n  ".join(elems), h)


def _render_code_svg(
    block: CodePreviewVisual, x: int, y: int, w: int, pal: _SvgPalette
) -> tuple[str, int]:
    lines = block.code.splitlines()[:18]
    line_h = 16
    h = 46 + len(lines) * line_h + 12
    elems = _svg_card_frame(block.title, x, y, w, h, pal)
    elems.append(
        f'<rect x="{x + 14}" y="{y + 36}" width="{w - 28}" '
        f'height="{len(lines) * line_h + 12}" rx="6" fill="{pal.card_alt}" '
        f'stroke="{pal.border}" stroke-width="1"/>'
    )
    hl_set = set(block.highlights)
    for idx, line in enumerate(lines):
        lineno = block.start_line + idx
        ly = y + 52 + idx * line_h
        if lineno in hl_set:
            elems.append(
                f'<rect x="{x + 16}" y="{ly - 11}" width="{w - 32}" '
                f'height="{line_h}" fill="{pal.accent_soft}"/>'
            )
        elems.append(
            f'<text x="{x + 24}" y="{ly}" fill="{pal.subtext}" '
            f'font-family="monospace" font-size="10">{lineno:3d}</text>'
        )
        elems.append(
            f'<text x="{x + 54}" y="{ly}" fill="{pal.text}" '
            f'font-family="monospace" font-size="10">{xml_escape(_truncate(line, 86))}</text>'
        )
    return ("\n  ".join(elems), h)


def _render_annotation_svg(
    block: AnnotationVisual, x: int, y: int, w: int, pal: _SvgPalette
) -> tuple[str, int]:
    canvas_w = w - 28
    ratio = block.image_height / max(1, block.image_width)
    canvas_h = max(120, min(260, int(canvas_w * ratio)))
    legend_h = min(6, len(block.regions)) * 20
    h = 46 + canvas_h + 16 + legend_h
    cx = x + 14
    cy = y + 36
    elems = _svg_card_frame(block.title, x, y, w, h, pal)
    elems.append(
        f'<rect x="{cx}" y="{cy}" width="{canvas_w}" height="{canvas_h}" rx="6" '
        f'fill="{pal.card_alt}" stroke="{pal.border}" stroke-width="1"/>'
    )
    for idx, reg in enumerate(block.regions[:12], start=1):
        rx = cx + reg.x * canvas_w
        ry = cy + reg.y * canvas_h
        rw = max(8.0, reg.width * canvas_w)
        rh = max(8.0, reg.height * canvas_h)
        col = _status_color(reg.severity, pal)
        badge_y = max(float(cy), ry - 14)
        elems.append(
            f'<rect x="{rx:.1f}" y="{ry:.1f}" width="{rw:.1f}" height="{rh:.1f}" rx="4" '
            f'fill="none" stroke="{col}" stroke-width="2" stroke-dasharray="4 2"/>'
        )
        elems.append(
            f'<rect x="{rx:.1f}" y="{badge_y:.1f}" width="18" height="14" rx="3" fill="{col}"/>'
        )
        elems.append(
            f'<text x="{rx + 9:.1f}" y="{badge_y + 11:.1f}" text-anchor="middle" '
            f'fill="{pal.bg}" font-family="monospace" font-size="9" font-weight="700">{idx}</text>'
        )
    for idx, reg in enumerate(block.regions[:6], start=1):
        ly = cy + canvas_h + 18 + (idx - 1) * 20
        txt = f"[{idx}] {reg.label}" + (f" — {reg.note}" if reg.note else "")
        elems.append(
            f'<text x="{cx}" y="{ly}" fill="{pal.subtext}" '
            f'font-family="sans-serif" font-size="11">{xml_escape(_truncate(txt, 88))}</text>'
        )
    return ("\n  ".join(elems), h)


def _render_extended_svg(
    block: VisualBlock, x: int, y: int, w: int, pal: _SvgPalette
) -> tuple[str, int]:
    """Render SVG fragments for the extended 16 domain VisualBlock variants."""
    if isinstance(block, MoleculeVisual):
        ch = 190
        h = 56 + ch
        elems = _svg_card_frame(
            f"{block.title}" + (f" ({block.formula})" if block.formula else ""), x, y, w, h, pal
        )
        cx, cy, cw = x + 14, y + 36, w - 28
        elems.append(
            f'<rect x="{cx}" y="{cy}" width="{cw}" height="{ch}" rx="6" '
            f'fill="{pal.card_alt}" stroke="{pal.border}" stroke-width="1"/>'
        )
        for b in block.bonds:
            if b.a < len(block.atoms) and b.b < len(block.atoms):
                aa, ab = block.atoms[b.a], block.atoms[b.b]
                ax, ay = cx + aa.x * cw, cy + aa.y * ch
                bx, by = cx + ab.x * cw, cy + ab.y * ch
                elems.append(
                    f'<line x1="{ax:.1f}" y1="{ay:.1f}" x2="{bx:.1f}" y2="{by:.1f}" '
                    f'stroke="{pal.accent if b.aromatic else pal.text}" '
                    f'stroke-width="{1.5 + 0.8 * b.order:.1f}"/>'
                )
        for a in block.atoms:
            ax, ay = cx + a.x * cw, cy + a.y * ch
            elems.append(
                f'<circle cx="{ax:.1f}" cy="{ay:.1f}" r="10" fill="{pal.card_bg}" '
                f'stroke="{pal.accent}" stroke-width="1.5"/>'
            )
            elems.append(
                f'<text x="{ax:.1f}" y="{ay + 4:.1f}" text-anchor="middle" fill="{pal.text}" '
                f'font-family="monospace" font-size="10">{xml_escape(a.element)}</text>'
            )
        return ("\n  ".join(elems), h)

    if isinstance(block, MathVisual):
        ch = 100
        h = 54 + ch + min(4, len(block.steps)) * 18
        elems = _svg_card_frame(block.title, x, y, w, h, pal)
        cx, cy, cw = x + 14, y + 36, w - 28
        elems.append(
            f'<rect x="{cx}" y="{cy}" width="{cw}" height="{ch}" rx="6" fill="{pal.card_alt}"/>'
        )
        for p in block.primitives:
            px, py = cx + p.x * cw, cy + p.y * ch
            if p.kind == "line":
                elems.append(
                    f'<line x1="{px:.1f}" y1="{py:.1f}" x2="{cx + p.x2 * cw:.1f}" '
                    f'y2="{cy + p.y2 * ch:.1f}" stroke="{pal.text}" stroke-width="1.5"/>'
                )
            elif p.kind == "radical":
                top_y = cy + p.y2 * ch
                elems.append(
                    f'<polyline points="{px:.1f},{py:.1f} {px + 8:.1f},{py + 10:.1f} '
                    f'{px + 14:.1f},{top_y:.1f} {cx + p.x2 * cw:.1f},{top_y:.1f}" '
                    f'fill="none" stroke="{pal.accent}" stroke-width="1.5"/>'
                )
            else:
                fs = max(10, int(18 * p.size))
                elems.append(
                    f'<text x="{px:.1f}" y="{py:.1f}" fill="{pal.text}" '
                    f'font-family="serif" font-size="{fs}">{xml_escape(p.text)}</text>'
                )
        for idx, st in enumerate(block.steps[:4]):
            elems.append(
                f'<text x="{cx}" y="{cy + ch + 18 + idx * 18}" fill="{pal.subtext}" '
                f'font-family="sans-serif" font-size="11">{xml_escape(_truncate(st, 88))}</text>'
            )
        return ("\n  ".join(elems), h)

    if isinstance(block, MapVisual):
        ch = 180
        h = 56 + ch
        elems = _svg_card_frame(block.title, x, y, w, h, pal)
        cx, cy, cw = x + 14, y + 36, w - 28
        elems.append(
            f'<rect x="{cx}" y="{cy}" width="{cw}" height="{ch}" rx="6" fill="{pal.card_alt}"/>'
        )
        for layer in block.layers:
            pts_raw = layer.get("points") or []
            if not isinstance(pts_raw, list) or len(pts_raw) < 3:
                continue
            pts_s = " ".join(f"{cx + p[0] * cw:.1f},{cy + p[1] * ch:.1f}" for p in pts_raw)
            fill = pal.accent_soft if layer.get("highlighted") else pal.card_bg
            stroke = pal.accent if layer.get("highlighted") else pal.border
            elems.append(
                f'<polygon points="{pts_s}" fill="{fill}" stroke="{stroke}" stroke-width="1"/>'
            )
        for pin in block.pins[:16]:
            px, py = cx + pin.nx * cw, cy + pin.ny * ch
            elems.append(f'<circle cx="{px:.1f}" cy="{py:.1f}" r="4" fill="{pal.good}"/>')
            elems.append(
                f'<text x="{px + 6:.1f}" y="{py + 3:.1f}" fill="{pal.text}" '
                f'font-family="sans-serif" font-size="10">'
                f"{xml_escape(_truncate(pin.label, 24))}</text>"
            )
        return ("\n  ".join(elems), h)

    if isinstance(block, FlowVisual):
        ch = 200
        h = 56 + ch
        elems = _svg_card_frame(block.title, x, y, w, h, pal)
        cx, cy, cw = x + 14, y + 36, w - 28
        elems.append(
            f'<rect x="{cx}" y="{cy}" width="{cw}" height="{ch}" rx="6" fill="{pal.card_alt}"/>'
        )
        for rt in block.routes:
            if len(rt) >= 2:
                pts_s = " ".join(f"{cx + pt[0] * cw:.1f},{cy + pt[1] * ch:.1f}" for pt in rt)
                elems.append(
                    f'<polyline points="{pts_s}" fill="none" stroke="{pal.accent}" '
                    f'stroke-width="1.5" marker-end="url(#sidrArrow)"/>'
                )
        for n in block.nodes:
            nx = cx + (n.x or 0.1) * cw
            ny = cy + (n.y or 0.1) * ch
            nw = max(44.0, (n.w or 0.18) * cw)
            nh = max(24.0, (n.h or 0.12) * ch)
            elems.append(
                f'<rect x="{nx:.1f}" y="{ny:.1f}" width="{nw:.1f}" height="{nh:.1f}" rx="6" '
                f'fill="{pal.card_bg}" stroke="{pal.border}" stroke-width="1.2"/>'
            )
            elems.append(
                f'<text x="{nx + nw * 0.5:.1f}" y="{ny + nh * 0.55:.1f}" text-anchor="middle" '
                f'fill="{pal.text}" font-family="sans-serif" font-size="10">'
                f"{xml_escape(_truncate(n.label, 20))}</text>"
            )
        return ("\n  ".join(elems), h)

    # Generic structured summary frame for remaining block types (note, quiz, ticket, medal, etc.)
    md_lines = [ln for ln in export_block_markdown(block).splitlines()[1:] if ln.strip()][:8]
    h = 54 + max(1, len(md_lines)) * 18
    title_txt = getattr(block, "title", block.kind.title())
    elems = _svg_card_frame(f"[{block.kind}] {title_txt}", x, y, w, h, pal)
    for idx, ln in enumerate(md_lines):
        elems.append(
            f'<text x="{x + 16}" y="{y + 46 + idx * 18}" fill="{pal.subtext}" '
            f'font-family="sans-serif" font-size="11">{xml_escape(_truncate(ln, 90))}</text>'
        )
    return ("\n  ".join(elems), h)


def export_visual_svg(
    payload: VisualPayload,
    *,
    dark: bool | None = None,
    width: int = 760,
) -> str:
    """Export a validated `VisualPayload` to clean standalone XML-escaped SVG."""
    use_dark = (payload.theme_hint != "light") if dark is None else dark
    pal = _DARK_PALETTE if use_dark else _LIGHT_PALETTE
    w = max(420, min(1600, int(width)))
    margin = 16
    inner_w = w - margin * 2

    body_svg: list[str] = []
    cur_y = 64 if not payload.summary else 84

    for block in payload.blocks:
        if isinstance(block, CardVisual):
            frag, bh = _render_card_svg(block, margin, cur_y, inner_w, pal)
        elif isinstance(block, TableVisual):
            frag, bh = _render_table_svg(block, margin, cur_y, inner_w, pal)
        elif isinstance(block, ChecklistVisual):
            frag, bh = _render_checklist_svg(block, margin, cur_y, inner_w, pal)
        elif isinstance(block, ChartVisual):
            frag, bh = _render_chart_svg(block, margin, cur_y, inner_w, pal)
        elif isinstance(block, DiagramVisual):
            frag, bh = _render_diagram_svg(block, margin, cur_y, inner_w, pal)
        elif isinstance(block, CodePreviewVisual):
            frag, bh = _render_code_svg(block, margin, cur_y, inner_w, pal)
        elif isinstance(block, AnnotationVisual):
            frag, bh = _render_annotation_svg(block, margin, cur_y, inner_w, pal)
        else:
            frag, bh = _render_extended_svg(block, margin, cur_y, inner_w, pal)
        body_svg.append(frag)
        cur_y += bh + 12

    total_h = max(140, cur_y + 8)
    safe_title = xml_escape(payload.title)
    header_svg = [
        f'<text x="{margin}" y="34" fill="{pal.text}" '
        f'font-family="sans-serif" font-size="18" font-weight="700">{safe_title}</text>',
    ]
    if payload.summary:
        safe_sum = xml_escape(_truncate(payload.summary, 98))
        header_svg.append(
            f'<text x="{margin}" y="54" fill="{pal.subtext}" '
            f'font-family="sans-serif" font-size="12">{safe_sum}</text>'
        )

    arrow_marker = (
        '<marker id="sidrArrow" markerWidth="8" markerHeight="6" '
        'refX="7" refY="3" orient="auto">'
    )
    return (
        f'<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="{total_h}" '
        f'viewBox="0 0 {w} {total_h}" role="img" aria-label="{xml_escape(payload.alt_text)}">\n'
        f"  <title>{safe_title}</title>\n"
        f"  <desc>{xml_escape(payload.alt_text)}</desc>\n"
        f"  <defs>\n"
        f"    {arrow_marker}\n"
        f'      <polygon points="0 0, 8 3, 0 6" fill="{pal.accent}"/>\n'
        f"    </marker>\n"
        f"  </defs>\n"
        f'  <rect x="0" y="0" width="{w}" height="{total_h}" fill="{pal.bg}"/>\n'
        f'  {"  ".join(header_svg)}\n'
        f'  {chr(10).join("  " + line for line in body_svg)}\n'
        f"</svg>\n"
    )
