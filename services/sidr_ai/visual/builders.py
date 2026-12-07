"""Typed VisualPayload builders & secret redaction helpers."""

from __future__ import annotations

import json
import uuid
from collections.abc import Iterable, Mapping, Sequence
from typing import Any, Literal

from ..research.citations import CitationTracker
from ..security.redaction import redact_payload, redact_secrets
from .exporters import build_fallback_markdown
from .schemas import (
    MAX_CHART_POINTS,
    MAX_CHECKLIST_ITEMS,
    MAX_DIAGRAM_NODES,
    MAX_TABLE_ROWS,
    MAX_VISUAL_BLOCKS,
    CardVisual,
    ChartPoint,
    ChartVisual,
    ChecklistItem,
    ChecklistVisual,
    DiagramEdge,
    DiagramNode,
    DiagramVisual,
    MetricItem,
    TableVisual,
    VisualBlock,
    VisualPayload,
)


def _r(val: Any) -> str:
    return redact_secrets(str(val or ""))


def _deep_redact(val: Any) -> Any:
    if isinstance(val, str):
        return redact_secrets(val)
    if isinstance(val, list):
        return [_deep_redact(x) for x in val]
    if isinstance(val, dict):
        return {k: _deep_redact(v) for k, v in val.items()}
    return val


def build_visual_payload(
    title: str,
    blocks: Sequence[VisualBlock],
    *,
    summary: str = "",
    alt_text: str = "",
    visual_id: str = "",
    theme_hint: Literal["auto", "dark", "light"] = "auto",
    metadata: Mapping[str, Any] | None = None,
) -> VisualPayload:
    """Validate blocks, redact secrets, synthesize fallback_markdown & alt_text."""
    trimmed_blocks = list(blocks[:MAX_VISUAL_BLOCKS])
    clean_title = _r(title).strip() or "Visual Response"
    clean_summary = _r(summary).strip()

    redacted_dicts = [_deep_redact(blk.model_dump()) for blk in trimmed_blocks]
    tmp_fallback = build_fallback_markdown(clean_title, clean_summary, trimmed_blocks)
    clean_fallback = _r(tmp_fallback).strip() or clean_title

    auto_alt = f"{clean_title}: " + ", ".join(b.alt_text for b in trimmed_blocks if b.alt_text)
    clean_alt = _r(alt_text or auto_alt).strip()[:980] or clean_title

    raw_payload: dict[str, Any] = {
        "schema_version": 1,
        "visual_id": (visual_id.strip() or f"vis-{uuid.uuid4().hex[:10]}")[:64],
        "title": clean_title[:160],
        "summary": clean_summary[:400],
        "alt_text": clean_alt,
        "fallback_markdown": clean_fallback[:32000],
        "theme_hint": theme_hint,
        "blocks": redacted_dicts,
        "metadata": redact_payload(dict(metadata or {})),
    }
    return VisualPayload.model_validate(raw_payload)


def redact_visual_payload(payload: VisualPayload) -> VisualPayload:
    """Return a validated copy of `VisualPayload` with all text redacted of secrets."""
    raw = _deep_redact(payload.model_dump())
    return VisualPayload.model_validate(raw)


def parse_visual_payload(raw: str | Mapping[str, Any]) -> VisualPayload:
    """Parse JSON string or mapping into a validated, secret-redacted `VisualPayload`."""
    obj = json.loads(raw) if isinstance(raw, str) else dict(raw)
    if not isinstance(obj, dict):
        raise ValueError("Visual payload must be a JSON object")
    clean = dict(obj)
    clean_title = _r(clean.get("title") or "Visual Response").strip()[:160]
    clean["title"] = clean_title
    if "blocks" in clean and isinstance(clean["blocks"], list):
        clean["blocks"] = [_deep_redact(b) for b in clean["blocks"][:MAX_VISUAL_BLOCKS]]

    # Fill alt_text / fallback_markdown if omitted before schema check, still enforcing non-empty
    payload_pre = VisualPayload.model_validate(
        {
            **clean,
            "summary": _r(clean.get("summary") or "")[:400],
            "alt_text": _r(clean.get("alt_text") or clean_title).strip()[:980],
            "fallback_markdown": _r(clean.get("fallback_markdown") or clean_title).strip(),
        }
    )
    if not clean.get("fallback_markdown"):
        regenerated = build_fallback_markdown(
            payload_pre.title, payload_pre.summary, payload_pre.blocks
        )
        payload_pre = VisualPayload.model_validate(
            {
                **payload_pre.model_dump(),
                "fallback_markdown": _r(regenerated)[:32000],
            }
        )
    return redact_visual_payload(payload_pre)


def build_research_comparison_visual(
    tracker: CitationTracker,
    *,
    topic: str = "Research Source Comparison",
) -> VisualPayload:
    """Convert `CitationTracker` sources and conflicts into a comparison Table + Card."""
    sources = tracker.sources[:MAX_TABLE_ROWS]
    rows: list[list[str]] = []
    for src in sources:
        claim_txt = src.claims[0] if src.claims else src.snippet
        rows.append(
            [
                f"[{src.index}]",
                _r(src.title or src.url)[:80],
                _r(src.freshness_label or "-")[:40],
                _r(src.provider or "web")[:24],
                _r(claim_txt or src.url)[:120],
            ]
        )
    if not rows:
        rows.append(["-", "No sources collected", "-", "-", "-"])

    table_blk = TableVisual(
        title="Sources & Claims Comparison",
        columns=["#", "Source", "Freshness", "Provider", "Key Claim"],
        rows=rows,
        caption=f"{len(tracker.sources)} deduplicated source(s)",
        alt_text=f"Comparison table of {len(tracker.sources)} cited sources for {topic}",
    )

    blocks: list[VisualBlock] = [table_blk]
    conflicts = tracker.detect_conflicts()
    if conflicts:
        items = [
            ChecklistItem(
                label=(
                    f"[{c.source_a}] vs [{c.source_b}] "
                    f"({', '.join(c.topic_terms[:3]) or 'claim'})"
                ),
                checked=False,
                status="blocked",
                detail=_r(c.reason)[:180],
            )
            for c in conflicts[:MAX_CHECKLIST_ITEMS]
        ]
        blocks.append(
            ChecklistVisual(
                title=f"Flagged Conflicts ({len(conflicts)})",
                items=items,
                alt_text=f"{len(conflicts)} conflicting claims detected across cited sources",
            )
        )

    return build_visual_payload(
        title=f"Research: {topic}",
        summary=f"{len(tracker.sources)} sources analyzed, {len(conflicts)} conflicts flagged",
        blocks=blocks,
        metadata={"kind": "research_comparison", "source_count": len(tracker.sources)},
    )


def _step_to_diagram_status(
    step_status: str,
) -> Literal["normal", "active", "done", "warn", "failed"]:
    norm = step_status.strip().upper()
    if norm == "COMPLETED":
        return "done"
    if norm in ("RUNNING", "RETRYING"):
        return "active"
    if norm in ("AWAITING_APPROVAL", "PAUSED"):
        return "warn"
    if norm in ("FAILED", "CANCELLED"):
        return "failed"
    return "normal"


def _step_to_checklist_status(
    step_status: str,
) -> Literal["pending", "in_progress", "done", "blocked", "failed"]:
    norm = step_status.strip().upper()
    if norm == "COMPLETED":
        return "done"
    if norm in ("RUNNING", "RETRYING"):
        return "in_progress"
    if norm in ("AWAITING_APPROVAL", "PAUSED"):
        return "blocked"
    if norm in ("FAILED", "CANCELLED"):
        return "failed"
    return "pending"


def build_task_plan_visual(task: Any) -> VisualPayload:
    """Convert a `TaskRecord` or task dict into a Timeline Diagram + Step Checklist."""
    data = task.to_dict() if hasattr(task, "to_dict") else dict(task)
    task_id = str(data.get("task_id") or "task")
    title = _r(data.get("title") or data.get("goal") or "Background Task Plan")[:120]
    status = str(data.get("status") or "PLANNING")
    raw_steps = list(data.get("steps") or [])[:MAX_DIAGRAM_NODES]

    nodes: list[DiagramNode] = []
    edges: list[DiagramEdge] = []
    chk_items: list[ChecklistItem] = []

    for idx, st in enumerate(raw_steps):
        st_dict = st if isinstance(st, dict) else st.to_dict()
        nid = f"s{idx + 1}"
        st_title = _r(st_dict.get("title") or f"Step {idx + 1}")[:90]
        st_status = str(st_dict.get("status") or "PENDING")
        specialist = str(st_dict.get("specialist") or "agent")
        tier = int(st_dict.get("risk_tier", 0) or 0)
        nodes.append(
            DiagramNode(
                id=nid,
                label=st_title,
                role=f"{specialist} · T{tier}",
                status=_step_to_diagram_status(st_status),
                timestamp=f"#{idx + 1}",
            )
        )
        if idx > 0:
            edges.append(DiagramEdge(source=f"s{idx}", target=nid))
        chk_items.append(
            ChecklistItem(
                label=st_title,
                checked=(st_status.upper() == "COMPLETED"),
                status=_step_to_checklist_status(st_status),
                detail=f"{specialist} (Tier {tier})",
            )
        )

    if not nodes:
        nodes.append(
            DiagramNode(id="s1", label=title, role=status, status=_step_to_diagram_status(status))
        )
        chk_items.append(
            ChecklistItem(label=title, checked=False, status=_step_to_checklist_status(status))
        )

    blocks: list[VisualBlock] = [
        DiagramVisual(
            title=f"Execution Timeline ({status})",
            diagram_type="timeline",
            nodes=nodes,
            edges=edges,
            alt_text=f"Task {task_id} execution timeline with {len(nodes)} steps",
        ),
        ChecklistVisual(
            title="Step Checkpoints",
            items=chk_items[:MAX_CHECKLIST_ITEMS],
            alt_text=f"Checklist of {len(chk_items)} steps for {title}",
        ),
    ]
    return build_visual_payload(
        title=f"Plan: {title}",
        summary=f"Task {task_id} · status {status} ({len(raw_steps)} steps)",
        blocks=blocks,
        metadata={"kind": "task_plan", "task_id": task_id, "status": status},
    )


def _metric_status(pct: float) -> Literal["normal", "good", "warn", "critical"]:
    if pct >= 85.0:
        return "critical"
    if pct >= 70.0:
        return "warn"
    return "good"


def build_diagnostics_visual(
    diag: Mapping[str, Any],
    *,
    title: str = "System Diagnostics",
) -> VisualPayload:
    """Convert `collect_offline_diagnostics()` dict into a Metrics Card + Utilization Chart."""
    metrics: list[MetricItem] = []
    chart_pts: list[ChartPoint] = []

    cpu = diag.get("cpu_percent")
    if isinstance(cpu, (int, float)):
        st = _metric_status(float(cpu))
        metrics.append(MetricItem(label="CPU Load", value=f"{cpu:.1f}", unit="%", status=st))
        chart_pts.append(ChartPoint(label="CPU", value=round(float(cpu), 1), status=st))

    mem_pct = diag.get("memory_percent") or diag.get("ram_percent")
    mem_used = diag.get("memory_used_gb") or diag.get("ram_used_gb")
    mem_tot = diag.get("memory_total_gb") or diag.get("ram_total_gb")
    if isinstance(mem_pct, (int, float)):
        st = _metric_status(float(mem_pct))
        val_s = (
            f"{mem_used:.1f}/{mem_tot:.1f}G ({mem_pct:.0f}%)"
            if isinstance(mem_used, (int, float)) and isinstance(mem_tot, (int, float))
            else f"{mem_pct:.1f}%"
        )
        metrics.append(MetricItem(label="Memory", value=val_s, status=st))
        chart_pts.append(ChartPoint(label="RAM", value=round(float(mem_pct), 1), status=st))

    disk_pct = diag.get("disk_percent")
    if isinstance(disk_pct, (int, float)):
        st = _metric_status(float(disk_pct))
        metrics.append(MetricItem(label="Disk", value=f"{disk_pct:.1f}", unit="%", status=st))
        chart_pts.append(ChartPoint(label="Disk", value=round(float(disk_pct), 1), status=st))

    gpu = diag.get("gpu_temp_c") or diag.get("gpu_percent")
    if isinstance(gpu, (int, float)):
        metrics.append(MetricItem(label="GPU", value=f"{gpu:.0f}", status="normal"))

    # Add any remaining scalar diagnostics neatly
    for key in ("uptime", "load_avg", "hostname", "kernel"):
        if key in diag and diag[key] not in (None, ""):
            metrics.append(
                MetricItem(label=key.replace("_", " ").title(), value=_r(diag[key])[:40])
            )

    if not metrics:
        for k, v in list(diag.items())[:6]:
            metrics.append(MetricItem(label=_r(k)[:40], value=_r(v)[:48]))

    blocks: list[VisualBlock] = [
        CardVisual(
            title="Host Telemetry Snapshot",
            subtitle=_r(diag.get("hostname") or "Local Wayland Session"),
            metrics=metrics[:12],
            alt_text=f"System health card with {len(metrics)} telemetry metrics",
        )
    ]
    if chart_pts:
        blocks.append(
            ChartVisual(
                title="Resource Utilization (%)",
                chart_type="bar",
                series_label="Usage",
                unit="%",
                points=chart_pts[:MAX_CHART_POINTS],
                alt_text="Bar chart showing CPU, RAM, and Disk utilization percentages",
            )
        )

    return build_visual_payload(
        title=title,
        summary="On-demand hardware & OS health overview",
        blocks=blocks,
        metadata={"kind": "system_diagnostics"},
    )


def build_key_value_table_visual(
    title: str,
    rows: Iterable[tuple[str, str]],
    *,
    col_key: str = "Key",
    col_val: str = "Value",
) -> VisualPayload:
    """Create a simple two-column table VisualPayload with secret redaction."""
    tbl_rows = [[_r(k)[:100], _r(v)[:200]] for k, v in list(rows)[:MAX_TABLE_ROWS]]
    tbl = TableVisual(
        title=_r(title)[:120],
        columns=[_r(col_key)[:40], _r(col_val)[:40]],
        rows=tbl_rows,
        alt_text=f"{title}: table with {len(tbl_rows)} rows",
    )
    return build_visual_payload(title=title, blocks=[tbl])
