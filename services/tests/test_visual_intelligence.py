"""Phase 10 tests: Visual Intelligence schemas, builders, Markdown/SVG exporters & runtime."""

from __future__ import annotations

import json
import xml.etree.ElementTree as ET
from pathlib import Path

import pytest
from pydantic import ValidationError
from sidr_ai.agent import AgentRequest, SidrAgentRunner
from sidr_ai.cli import main as cli_main
from sidr_ai.research import CitationTracker
from sidr_ai.runtime import TaskManager
from sidr_ai.visual import (
    MAX_CHART_POINTS,
    MAX_CODE_LINES,
    MAX_DIAGRAM_NODES,
    MAX_TABLE_ROWS,
    AnnotationRegion,
    AnnotationVisual,
    CardVisual,
    ChartPoint,
    ChartVisual,
    ChecklistItem,
    ChecklistVisual,
    CodePreviewVisual,
    DiagramEdge,
    DiagramNode,
    DiagramVisual,
    MetricItem,
    TableVisual,
    VisualPayload,
    build_diagnostics_visual,
    build_research_comparison_visual,
    build_task_plan_visual,
    build_visual_payload,
    export_visual_markdown,
    export_visual_svg,
    parse_visual_payload,
)


def test_schema_validation_accessibility_and_bounds_enforcement() -> None:
    # Blank fallback_markdown or alt_text rejected strictly
    card = CardVisual(
        title="Health",
        metrics=[MetricItem(label="CPU", value="14", unit="%", status="good")],
        alt_text="CPU at 14%",
    )
    with pytest.raises(ValidationError):
        VisualPayload(
            title="Bad",
            alt_text="alt",
            fallback_markdown="   ",
            blocks=[card],
        )

    # Exceeding MAX_TABLE_ROWS rejected
    with pytest.raises(ValidationError):
        TableVisual(
            title="Huge Table",
            columns=["A", "B"],
            rows=[["1", "2"] for _ in range(MAX_TABLE_ROWS + 1)],
            alt_text="Huge table",
        )

    # Row wider than columns rejected
    with pytest.raises(ValidationError):
        TableVisual(
            title="Wide Row",
            columns=["A", "B"],
            rows=[["1", "2", "3"]],
            alt_text="Wide row",
        )

    # Exceeding MAX_CHART_POINTS rejected
    with pytest.raises(ValidationError):
        ChartVisual(
            title="Too Many Points",
            points=[ChartPoint(label=f"p{i}", value=float(i)) for i in range(MAX_CHART_POINTS + 1)],
            alt_text="Too many points",
        )

    # Unknown diagram edge target & excessive node count rejected
    with pytest.raises(ValidationError):
        DiagramVisual(
            title="Broken Edges",
            nodes=[DiagramNode(id="a", label="Start")],
            edges=[DiagramEdge(source="a", target="missing")],
            alt_text="Broken edge diagram",
        )
    with pytest.raises(ValidationError):
        DiagramVisual(
            title="Too Many Nodes",
            nodes=[
                DiagramNode(id=f"n{i}", label=f"Node {i}")
                for i in range(MAX_DIAGRAM_NODES + 1)
            ],
            alt_text="Oversized diagram",
        )

    # Exceeding MAX_CODE_LINES rejected
    with pytest.raises(ValidationError):
        CodePreviewVisual(
            title="Long Snippet",
            code="\n".join("x = 1" for _ in range(MAX_CODE_LINES + 1)),
            alt_text="Long snippet",
        )


def test_secret_redaction_and_builders() -> None:
    secret_tok = "sk-proj-secret1234567890abcdef"
    payload = parse_visual_payload(
        {
            "title": f"Audit Report using {secret_tok}",
            "summary": "Bearer ghp_1234567890abcdefghijklmnopqr found",
            "blocks": [
                {
                    "kind": "card",
                    "title": "Token Leak Check",
                    "body": f"Secret {secret_tok}",
                    "metrics": [{"label": "Key", "value": secret_tok}],
                    "alt_text": f"Alt {secret_tok}",
                }
            ],
        }
    )
    dumped = json.dumps(payload.model_dump())
    assert secret_tok not in dumped
    assert "ghp_1234567890abcdefghijklmnopqr" not in dumped
    assert "REDACTED" in dumped
    assert "Token Leak Check" in payload.fallback_markdown

    tracker = CitationTracker()
    tracker.add_source(
        url="https://example.com/wayland?utm_source=test",
        title="Wayland Report",
        snippet="Compositor uses 120 ms latency.",
        provider="searxng",
        claims=["Latency is 120 ms"],
    )
    tracker.add_source(
        url="https://other.example/wayland",
        title="Alt Benchmark",
        snippet="Compositor uses 45 ms latency.",
        provider="brave",
        claims=["Latency is 45 ms"],
    )
    vis_cmp = build_research_comparison_visual(tracker, topic="Wayland Latency")
    assert any(b.kind == "table" for b in vis_cmp.blocks)
    assert "Sources & Claims Comparison" in vis_cmp.fallback_markdown

    diag_vis = build_diagnostics_visual(
        {"cpu_percent": 32.5, "ram_percent": 58.0, "memory_used_gb": 4.6, "memory_total_gb": 8.0}
    )
    assert [b.kind for b in diag_vis.blocks] == ["card", "chart"]


def test_markdown_and_xml_escaped_svg_export_across_all_blocks() -> None:
    xml_tricky = "Alpha <script> & \"quote\""
    blocks = [
        CardVisual(
            title=f"Card & {xml_tricky}",
            subtitle="Overview <test>",
            metrics=[MetricItem(label="RAM", value="4.2", unit="GB", status="good")],
            body="Lightweight mode",
            alt_text="Card metrics",
        ),
        TableVisual(
            title="Comparison | Matrix",
            columns=["Engine", "Memory"],
            rows=[["Sidr <Zero>", "0 MiB | idle"]],
            alt_text="Comparison matrix",
        ),
        ChecklistVisual(
            title="Release Gates",
            items=[
                ChecklistItem(label="Schema check", checked=True, status="done"),
                ChecklistItem(
                    label="SVG export",
                    checked=False,
                    status="in_progress",
                    detail="running",
                ),
            ],
            alt_text="Release gates checklist",
        ),
        ChartVisual(
            title="Latency Bar Chart",
            chart_type="bar",
            unit="ms",
            points=[
                ChartPoint(label="Cold", value=42.0, status="good"),
                ChartPoint(label="Warm", value=12.0, status="good"),
            ],
            alt_text="Bar chart",
        ),
        ChartVisual(
            title="Sparkline Trend",
            chart_type="sparkline",
            points=[
                ChartPoint(label="t1", value=10.0),
                ChartPoint(label="t2", value=25.0),
                ChartPoint(label="t3", value=18.0),
            ],
            alt_text="Sparkline chart",
        ),
        DiagramVisual(
            title="Pipeline Flow & Timeline",
            diagram_type="flowchart",
            nodes=[
                DiagramNode(id="n1", label="Ingest <HTML>", role="parser", status="done"),
                DiagramNode(id="n2", label="Render SVG", role="exporter", status="active"),
            ],
            edges=[DiagramEdge(source="n1", target="n2", label="valid & safe")],
            alt_text="Flowchart diagram",
        ),
        CodePreviewVisual(
            title="Python Preview",
            language="python",
            file_path="app.py",
            start_line=10,
            code="if a < b and c & d:\n    print('ok')",
            highlights=[10],
            alt_text="Code preview",
        ),
        AnnotationVisual(
            title="Screen Regions",
            image_width=1280,
            image_height=720,
            regions=[
                AnnotationRegion(
                    label="Primary Button <CTA>",
                    x=0.1,
                    y=0.2,
                    width=0.3,
                    height=0.15,
                    severity="warn",
                    note="Check contrast",
                )
            ],
            alt_text="Annotated regions",
        ),
    ]
    payload = build_visual_payload("Full Suite & <Demo>", blocks, summary="All 7 block kinds")
    md = export_visual_markdown(payload)
    assert "## Full Suite & <Demo>" in md
    assert "| Engine | Memory |" in md
    assert "0 MiB \\| idle" in md
    assert "- [x] **Schema check**" in md
    assert "```python" in md

    for dark_mode in (True, False):
        svg = export_visual_svg(payload, dark=dark_mode)
        assert svg.lstrip().startswith("<svg ")
        root = ET.fromstring(svg)
        assert root.tag.endswith("svg")
        bg_color = "#0B0C0E" if dark_mode else "#F6F7FA"
        assert bg_color in svg


def test_agent_runner_emits_visual_rendered_jsonl_and_task_plan(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]
) -> None:
    data_dir = tmp_path / "sidr_data"
    work_dir = tmp_path / "work"
    work_dir.mkdir(parents=True, exist_ok=True)
    cfg_path = tmp_path / "config.json"

    runner = SidrAgentRunner(data_dir=data_dir, working_dir=work_dir, config_path=cfg_path)
    monkeypatch.setattr(
        "sidr_ai.security.broker.collect_offline_diagnostics",
        lambda: {"cpu_percent": 18.0, "ram_percent": 41.0, "hostname": "sidr-host"},
    )

    res = runner.run_turn(
        AgentRequest(prompt="Check system status diagnostics", provider="offline"),
        emit_stdout=True,
    )
    assert res["ok"] is True
    assert "visual" in res
    out_lines = [json.loads(line) for line in capsys.readouterr().out.splitlines() if line.strip()]
    vis_events = [ev for ev in out_lines if ev.get("type") == "visual.rendered"]
    assert len(vis_events) == 1
    assert vis_events[0]["fallback_markdown"]
    assert vis_events[0]["visual"]["blocks"][0]["kind"] == "card"

    # Background task execution emits visual.rendered timeline + checklist
    bg_res = runner.run_background_task(
        "1. Inspect files\n2. Summarize findings",
        title="Inspect Workspace",
        specialist="researcher",
        execute=True,
        auto_approve_plan=True,
        emit_stdout=True,
    )
    assert bg_res["ok"] is True
    assert "visual" in bg_res
    bg_lines = [json.loads(line) for line in capsys.readouterr().out.splitlines() if line.strip()]
    assert any(ev.get("type") == "visual.rendered" for ev in bg_lines)


def test_sidr_visual_cli_render_and_export(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]
) -> None:
    data_dir = tmp_path / "sidr_data"
    out_dir = tmp_path / "exports"
    out_dir.mkdir(parents=True, exist_ok=True)
    task_mgr = TaskManager(data_dir=data_dir)
    task = task_mgr.create_task("Run build pipeline", title="Build Pipeline")
    vis_task = build_task_plan_visual(task)
    payload_json = json.dumps(vis_task.model_dump(), ensure_ascii=False)

    monkeypatch.setattr("sidr_ai.cli._dispatch_quickshell_event", lambda payload: True)

    # Render SVG to stdout
    assert (
        cli_main(
            [
                "visual",
                "--data-dir",
                str(data_dir),
                "render",
                "--json",
                payload_json,
                "--format",
                "svg",
                "--theme",
                "light",
            ]
        )
        == 0
    )
    svg_out = capsys.readouterr().out
    assert "<svg " in svg_out
    ET.fromstring(svg_out)

    # Emit visual.rendered event JSONL
    assert (
        cli_main(
            [
                "visual",
                "--data-dir",
                str(data_dir),
                "render",
                "--task-id",
                task.task_id,
                "--emit",
            ]
        )
        == 0
    )
    emitted = json.loads(capsys.readouterr().out.strip())
    assert emitted["type"] == "visual.rendered"
    assert emitted["fallback_markdown"]

    # Export Markdown to file and block protected /etc writes via PathPolicy
    md_dest = out_dir / "plan.md"
    assert (
        cli_main(
            [
                "visual",
                "--data-dir",
                str(data_dir),
                "export",
                "--json",
                payload_json,
                "--format",
                "markdown",
                "--output",
                str(md_dest),
            ]
        )
        == 0
    )
    exp_res = json.loads(capsys.readouterr().out)
    assert exp_res["ok"] is True
    assert "Execution Timeline" in md_dest.read_text(encoding="utf-8")

    assert (
        cli_main(
            [
                "visual",
                "--data-dir",
                str(data_dir),
                "export",
                "--json",
                payload_json,
                "--output",
                "/etc/sidr-forbidden.md",
            ]
        )
        == 1
    )
    capsys.readouterr()
