"""Tests for extended 23 visual block schemas, layout/chemistry/math/geo engines & choreography."""

from __future__ import annotations

from pathlib import Path

from sidr_ai.security.paths import PathPolicy
from sidr_ai.security.sandbox import SandboxedShellExecutor
from sidr_ai.tools.registry import create_default_registry
from sidr_ai.tools.schemas import ToolExecutionContext
from sidr_ai.visual import (
    MARK_KINDS,
    DrawChoreography,
    DrawEditOp,
    ScreenMark,
    apply_edit_ops,
    build_visual_payload,
    export_visual_markdown,
    export_visual_svg,
    parse_visual_payload,
)
from sidr_ai.visual.chemistry import layout_smiles_2d
from sidr_ai.visual.flow_layout import layout_layered_dag, layout_radial_tree
from sidr_ai.visual.geo_map import solve_triangle_sss
from sidr_ai.visual.math_layout import layout_latex_math


def test_chemistry_smiles_benzene_and_aspirin_coords() -> None:
    phenol = layout_smiles_2d("c1ccccc1O")
    assert phenol.formula == "C6H6O"
    assert len(phenol.atoms) == 7
    assert len(phenol.bonds) == 7
    assert all(0.0 <= a.x <= 1.0 and 0.0 <= a.y <= 1.0 for a in phenol.atoms)

    acetic = layout_smiles_2d("CC(=O)O")
    assert acetic.formula == "C2H4O2"
    assert any(b.order == 2 for b in acetic.bonds)


def test_flow_dag_and_radial_mindmap_layout() -> None:
    boxes, routes = layout_layered_dag(
        ["start", "auth", "loop", "done"],
        [("start", "auth"), ("auth", "loop"), ("loop", "auth"), ("loop", "done")],
        direction="LR",
    )
    assert set(boxes.keys()) == {"start", "auth", "loop", "done"}
    assert boxes["start"].x < boxes["done"].x
    assert len(routes) == 4

    coords = layout_radial_tree(
        ["root", "a", "b", "c"],
        [("root", "a"), ("root", "b"), ("a", "c")],
    )
    assert coords["root"] == (0.5, 0.5, 0)
    assert coords["c"][2] == 2


def test_latex_math_layout_and_triangle_sss() -> None:
    res = layout_latex_math(r"\frac{-b \pm \sqrt{b^2 - 4ac}}{2a}")
    assert any(p.kind == "line" for p in res.primitives)
    assert any(p.kind == "radical" for p in res.primitives)
    assert "\u00b1" in res.unicode_preview

    pts = solve_triangle_sss(3.0, 4.0, 5.0)
    assert len(pts) == 3
    p0, p1, p2 = pts
    d01 = ((p1[0] - p0[0]) ** 2 + (p1[1] - p0[1]) ** 2) ** 0.5
    d02 = ((p2[0] - p0[0]) ** 2 + (p2[1] - p0[1]) ** 2) ** 0.5
    assert abs(d01 - 5.0) < 1e-3
    assert abs(d02 - 4.0) < 1e-3


def test_extended_visual_blocks_parse_markdown_and_svg() -> None:
    secret_tok = "sk-proj-secret1234567890abcdef"
    raw_blocks = [
        {"kind": "note", "title": "Reminder", "body": f"Leak {secret_tok}", "alt_text": "Note"},
        {
            "kind": "mindmap",
            "title": "Architecture",
            "nodes": [
                {"id": "r", "label": "Sidr"},
                {"id": "a", "label": "QML", "parent_id": "r"},
                {"id": "b", "label": "Python", "parent_id": "r"},
            ],
            "alt_text": "Mindmap",
        },
        {"kind": "clip", "title": "Clipboard", "excerpt": "hello world", "alt_text": "Clip"},
        {
            "kind": "sources",
            "title": "Refs",
            "items": [{"title": "Doc", "url": "https://example.org", "domain": "example.org"}],
            "alt_text": "Sources",
        },
        {"kind": "photo", "title": "Cam", "image_path": "/tmp/a.png", "alt_text": "Photo"},
        {
            "kind": "legend",
            "title": "Legend",
            "items": [{"label": "Active", "color_role": "good"}],
            "alt_text": "Legend",
        },
        {
            "kind": "timeline",
            "title": "Milestones",
            "events": [{"date": "2026-12", "title": "Release", "status": "active"}],
            "alt_text": "Timeline",
        },
        {"kind": "molecule", "title": "Water", "smiles": "O", "alt_text": "H2O"},
        {
            "kind": "model",
            "title": "CubeRig",
            "parts": [{"shape": "cube", "label": "Core"}],
            "alt_text": "3D",
        },
        {
            "kind": "flow",
            "title": "Pipeline",
            "nodes": [{"id": "s", "label": "Start"}, {"id": "e", "label": "End"}],
            "edges": [{"source": "s", "target": "e"}],
            "alt_text": "Flow",
        },
        {"kind": "math", "title": "Euler", "latex": r"e^{i\pi} + 1 = 0", "alt_text": "Math"},
        {
            "kind": "geometry",
            "title": "Right Triangle",
            "shapes": [{"kind": "triangle", "sides": [3, 4, 5], "label": "3-4-5"}],
            "alt_text": "Geo",
        },
        {
            "kind": "map",
            "title": "APAC",
            "highlights": ["IN", "JP"],
            "pins": [{"label": "Tokyo", "lat": 35.68, "lon": 139.76}],
            "alt_text": "Map",
        },
        {
            "kind": "quiz",
            "title": "Quick Quiz",
            "questions": [
                {
                    "prompt": "Water formula?",
                    "options": ["H2O", "CO2"],
                    "answer_index": 0,
                }
            ],
            "alt_text": "Quiz",
        },
        {
            "kind": "ticket",
            "title": "Build Pass",
            "ticket_id": "SIDR-42",
            "status": "confirmed",
            "fields": [{"label": "Env", "value": "Wayland"}],
            "alt_text": "Ticket",
        },
        {
            "kind": "medal",
            "title": "100% Pass",
            "tier": "gold",
            "score": "100%",
            "alt_text": "Medal",
        },
    ]

    # Split into 2 Validated payloads (MAX_VISUAL_BLOCKS == 8 each)
    p1 = parse_visual_payload({"title": "Part 1", "blocks": raw_blocks[:8]})
    p2 = parse_visual_payload({"title": "Part 2", "blocks": raw_blocks[8:]})

    for p in (p1, p2):
        md = export_visual_markdown(p)
        svg = export_visual_svg(p)
        assert secret_tok not in md
        assert secret_tok not in svg
        assert svg.startswith("<svg ") and svg.strip().endswith("</svg>")

    assert build_visual_payload("Combined", p2.blocks[:4]).blocks[0].kind == "model"


def test_choreography_all_22_marks_and_incremental_edits(tmp_path: Path) -> None:
    assert len(MARK_KINDS) == 22
    marks = [
        ScreenMark(id=f"p{i}", kind=k, x=0.1, y=0.2, label=k)  # type: ignore[arg-type]
        for i, k in enumerate(MARK_KINDS, start=1)
    ]
    edited = apply_edit_ops(
        marks[:2],
        [
            DrawEditOp(
                op="update",
                mark_id="p1",
                patch={"label": "Updated ring", "color_role": "good"},
            ),
            DrawEditOp(op="remove", mark_id="p2"),
            DrawEditOp(
                op="add",
                mark=ScreenMark(id="p3", kind="step", step_num=1, x=0.4, y=0.5, label="Click"),
            ),
        ],
    )
    assert [m.id for m in edited] == ["p1", "p3"]
    assert edited[0].label == "Updated ring"

    choreo = DrawChoreography.model_validate(
        {
            "title": "Guided Walkthrough",
            "beats": [
                {
                    "beat_id": "b1",
                    "marks": [{"id": "p1", "kind": "box", "x": 0.2, "y": 0.3, "w": 0.2, "h": 0.1}],
                    "actions": [{"kind": "click", "label": "Press Run", "x": 0.3, "y": 0.35}],
                    "wait_for_user": True,
                },
                {
                    "beat_id": "b2",
                    "edits": [{"op": "update", "mark_id": "p1", "patch": {"color_role": "good"}}],
                },
            ],
        }
    )
    ipc = choreo.to_ipc_payload(active=True)
    assert ipc["type"] == "screen.annotation"
    assert len(ipc["timeline"]) == 2
    assert ipc["regions"][0]["severity"] == "good"

    # Exercise draw_on_screen and see_photo via ToolRegistry
    reg = create_default_registry()
    assert "draw_on_screen" in reg.tool_names()
    assert "see_photo" in reg.tool_names()
    emitted: list[tuple[str, dict[str, object]]] = []
    pol = PathPolicy(working_dir=tmp_path)
    ctx = ToolExecutionContext(
        path_policy=pol,
        shell_executor=SandboxedShellExecutor(),
        create_snapshot=lambda _p: None,
        collect_diagnostics=lambda: {},
        working_dir=tmp_path,
        emit_event=lambda k, **kw: emitted.append((k, kw)),
    )
    draw_res = reg.execute(
        "draw_on_screen",
        {"marks": [{"kind": "ring", "x": 0.5, "y": 0.5, "label": "Target"}]},
        ctx,
    )
    assert draw_res["ok"] is True
    assert emitted and emitted[0][0] == "screen.annotation"

    img_file = tmp_path / "photo.png"
    img_file.write_bytes(b"\x89PNG\r\n\x1a\n" + b"\x00" * 32)
    photo_res = reg.execute("see_photo", {"image_path": str(img_file)}, ctx)
    assert photo_res["ok"] is True
