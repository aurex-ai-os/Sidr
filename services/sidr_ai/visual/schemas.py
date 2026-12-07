"""Pydantic v2 typed schemas & size bounds for Phase 10 Visual Intelligence payloads."""

from __future__ import annotations

import uuid
from typing import Annotated, Any, Literal

from pydantic import BaseModel, ConfigDict, Field, model_validator

MAX_VISUAL_BLOCKS = 8
MAX_CARD_METRICS = 12
MAX_CARD_TAGS = 12
MAX_TABLE_COLUMNS = 12
MAX_TABLE_ROWS = 50
MAX_CHECKLIST_ITEMS = 50
MAX_CHART_POINTS = 60
MAX_DIAGRAM_NODES = 32
MAX_DIAGRAM_EDGES = 64
MAX_CODE_LINES = 80
MAX_ANNOTATION_REGIONS = 24


class _StrictVisualModel(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)


class MetricItem(_StrictVisualModel):
    label: str = Field(..., min_length=1, max_length=64)
    value: str = Field(..., min_length=1, max_length=64)
    unit: str = Field(default="", max_length=24)
    status: Literal["normal", "good", "warn", "critical"] = "normal"


class CardVisual(_StrictVisualModel):
    kind: Literal["card"] = "card"
    title: str = Field(..., min_length=1, max_length=140)
    subtitle: str = Field(default="", max_length=240)
    body: str = Field(default="", max_length=2000)
    metrics: list[MetricItem] = Field(default_factory=list, max_length=MAX_CARD_METRICS)
    tags: list[str] = Field(default_factory=list, max_length=MAX_CARD_TAGS)
    alt_text: str = Field(..., min_length=1, max_length=500)


class TableVisual(_StrictVisualModel):
    kind: Literal["table"] = "table"
    title: str = Field(..., min_length=1, max_length=140)
    columns: list[str] = Field(..., min_length=1, max_length=MAX_TABLE_COLUMNS)
    rows: list[list[str]] = Field(default_factory=list, max_length=MAX_TABLE_ROWS)
    caption: str = Field(default="", max_length=240)
    alt_text: str = Field(..., min_length=1, max_length=500)

    @model_validator(mode="after")
    def _validate_row_widths(self) -> TableVisual:
        col_n = len(self.columns)
        normalized: list[list[str]] = []
        for idx, row in enumerate(self.rows):
            if len(row) > col_n:
                raise ValueError(
                    f"Table row {idx} has {len(row)} cells, exceeding {col_n} columns"
                )
            padded = [str(cell)[:240] for cell in row] + [""] * (col_n - len(row))
            normalized.append(padded)
        self.rows = normalized
        return self


class ChecklistItem(_StrictVisualModel):
    label: str = Field(..., min_length=1, max_length=180)
    checked: bool = False
    status: Literal["pending", "in_progress", "done", "blocked", "failed"] = "pending"
    detail: str = Field(default="", max_length=200)


class ChecklistVisual(_StrictVisualModel):
    kind: Literal["checklist"] = "checklist"
    title: str = Field(..., min_length=1, max_length=140)
    items: list[ChecklistItem] = Field(..., min_length=1, max_length=MAX_CHECKLIST_ITEMS)
    alt_text: str = Field(..., min_length=1, max_length=500)


class ChartPoint(_StrictVisualModel):
    label: str = Field(..., min_length=1, max_length=48)
    value: float
    status: Literal["normal", "good", "warn", "critical"] = "normal"


class ChartVisual(_StrictVisualModel):
    kind: Literal["chart"] = "chart"
    title: str = Field(..., min_length=1, max_length=140)
    chart_type: Literal["bar", "line", "sparkline"] = "bar"
    series_label: str = Field(default="", max_length=80)
    unit: str = Field(default="", max_length=24)
    points: list[ChartPoint] = Field(..., min_length=1, max_length=MAX_CHART_POINTS)
    alt_text: str = Field(..., min_length=1, max_length=500)


class DiagramNode(_StrictVisualModel):
    id: str = Field(..., min_length=1, max_length=48)
    label: str = Field(..., min_length=1, max_length=100)
    role: str = Field(default="", max_length=48)
    status: Literal["normal", "active", "done", "warn", "failed"] = "normal"
    timestamp: str = Field(default="", max_length=48)


class DiagramEdge(_StrictVisualModel):
    source: str = Field(..., min_length=1, max_length=48)
    target: str = Field(..., min_length=1, max_length=48)
    label: str = Field(default="", max_length=64)


class DiagramVisual(_StrictVisualModel):
    kind: Literal["diagram"] = "diagram"
    title: str = Field(..., min_length=1, max_length=140)
    diagram_type: Literal["flowchart", "architecture", "timeline"] = "flowchart"
    nodes: list[DiagramNode] = Field(..., min_length=1, max_length=MAX_DIAGRAM_NODES)
    edges: list[DiagramEdge] = Field(default_factory=list, max_length=MAX_DIAGRAM_EDGES)
    alt_text: str = Field(..., min_length=1, max_length=500)

    @model_validator(mode="after")
    def _validate_edge_refs(self) -> DiagramVisual:
        node_ids = {n.id for n in self.nodes}
        for edge in self.edges:
            if edge.source not in node_ids or edge.target not in node_ids:
                raise ValueError(
                    f"Diagram edge {edge.source!r} -> {edge.target!r} references unknown node ID"
                )
        return self


class CodePreviewVisual(_StrictVisualModel):
    kind: Literal["code"] = "code"
    title: str = Field(..., min_length=1, max_length=140)
    language: str = Field(default="text", max_length=32)
    file_path: str = Field(default="", max_length=260)
    start_line: int = Field(default=1, ge=1, le=1_000_000)
    code: str = Field(..., min_length=1, max_length=16000)
    highlights: list[int] = Field(default_factory=list, max_length=32)
    alt_text: str = Field(..., min_length=1, max_length=500)

    @model_validator(mode="after")
    def _validate_line_count(self) -> CodePreviewVisual:
        lines = self.code.splitlines()
        if len(lines) > MAX_CODE_LINES:
            raise ValueError(
                f"CodePreviewVisual has {len(lines)} lines, "
                f"exceeding MAX_CODE_LINES={MAX_CODE_LINES}"
            )
        return self


class AnnotationRegion(_StrictVisualModel):
    label: str = Field(..., min_length=1, max_length=80)
    x: float = Field(..., ge=0.0, le=1.0)
    y: float = Field(..., ge=0.0, le=1.0)
    width: float = Field(..., gt=0.0, le=1.0)
    height: float = Field(..., gt=0.0, le=1.0)
    severity: Literal["info", "warn", "critical"] = "info"
    note: str = Field(default="", max_length=200)


class AnnotationVisual(_StrictVisualModel):
    kind: Literal["annotation"] = "annotation"
    title: str = Field(..., min_length=1, max_length=140)
    image_path: str = Field(default="", max_length=260)
    image_width: int = Field(default=1280, ge=1, le=16384)
    image_height: int = Field(default=720, ge=1, le=16384)
    regions: list[AnnotationRegion] = Field(
        default_factory=list, max_length=MAX_ANNOTATION_REGIONS
    )
    alt_text: str = Field(..., min_length=1, max_length=500)


class NoteVisual(_StrictVisualModel):
    kind: Literal["note"] = "note"
    title: str = Field(..., min_length=1, max_length=140)
    body: str = Field(..., min_length=1, max_length=4000)
    tone: Literal["info", "tip", "warn", "important"] = "info"
    tags: list[str] = Field(default_factory=list, max_length=MAX_CARD_TAGS)
    alt_text: str = Field(..., min_length=1, max_length=500)


class MindmapNode(_StrictVisualModel):
    id: str = Field(..., min_length=1, max_length=40)
    label: str = Field(..., min_length=1, max_length=100)
    parent_id: str = Field(default="", max_length=40)
    note: str = Field(default="", max_length=160)
    x: float | None = Field(default=None, ge=0.0, le=1.0)
    y: float | None = Field(default=None, ge=0.0, le=1.0)
    depth: int = Field(default=0, ge=0, le=12)


class MindmapVisual(_StrictVisualModel):
    kind: Literal["mindmap"] = "mindmap"
    title: str = Field(..., min_length=1, max_length=140)
    root_id: str = Field(default="", max_length=40)
    nodes: list[MindmapNode] = Field(..., min_length=1, max_length=40)
    alt_text: str = Field(..., min_length=1, max_length=500)

    @model_validator(mode="after")
    def _auto_layout_mindmap(self) -> MindmapVisual:
        if any(n.x is None or n.y is None for n in self.nodes):
            from .flow_layout import layout_radial_tree

            nids = [n.id for n in self.nodes]
            edges = [(n.parent_id, n.id) for n in self.nodes if n.parent_id]
            coords = layout_radial_tree(nids, edges, root_id=self.root_id or nids[0])
            for node in self.nodes:
                cx, cy, dp = coords.get(node.id, (0.5, 0.5, 0))
                if node.x is None:
                    node.x = cx
                if node.y is None:
                    node.y = cy
                node.depth = dp
        return self


class ClipVisual(_StrictVisualModel):
    kind: Literal["clip"] = "clip"
    title: str = Field(..., min_length=1, max_length=140)
    excerpt: str = Field(..., min_length=1, max_length=4000)
    source_app: str = Field(default="", max_length=80)
    timestamp: str = Field(default="", max_length=40)
    alt_text: str = Field(..., min_length=1, max_length=500)


class SourceEntry(_StrictVisualModel):
    title: str = Field(..., min_length=1, max_length=160)
    url: str = Field(default="", max_length=500)
    domain: str = Field(default="", max_length=120)
    snippet: str = Field(default="", max_length=400)
    freshness: str = Field(default="", max_length=40)


class SourcesVisual(_StrictVisualModel):
    kind: Literal["sources"] = "sources"
    title: str = Field(..., min_length=1, max_length=140)
    items: list[SourceEntry] = Field(..., min_length=1, max_length=24)
    alt_text: str = Field(..., min_length=1, max_length=500)


class PhotoVisual(_StrictVisualModel):
    kind: Literal["photo"] = "photo"
    title: str = Field(..., min_length=1, max_length=140)
    image_path: str = Field(..., min_length=1, max_length=300)
    caption: str = Field(default="", max_length=400)
    regions: list[AnnotationRegion] = Field(
        default_factory=list, max_length=MAX_ANNOTATION_REGIONS
    )
    alt_text: str = Field(..., min_length=1, max_length=500)


class LegendEntry(_StrictVisualModel):
    label: str = Field(..., min_length=1, max_length=80)
    color_role: Literal["accent", "info", "good", "warn", "critical", "muted"] = "accent"
    description: str = Field(default="", max_length=160)


class LegendVisual(_StrictVisualModel):
    kind: Literal["legend"] = "legend"
    title: str = Field(..., min_length=1, max_length=140)
    items: list[LegendEntry] = Field(..., min_length=1, max_length=24)
    alt_text: str = Field(..., min_length=1, max_length=500)


class TimelineEntry(_StrictVisualModel):
    date: str = Field(..., min_length=1, max_length=48)
    title: str = Field(..., min_length=1, max_length=120)
    detail: str = Field(default="", max_length=240)
    status: Literal["done", "active", "upcoming", "warn"] = "done"


class TimelineVisual(_StrictVisualModel):
    kind: Literal["timeline"] = "timeline"
    title: str = Field(..., min_length=1, max_length=140)
    events: list[TimelineEntry] = Field(..., min_length=1, max_length=32)
    alt_text: str = Field(..., min_length=1, max_length=500)


class AtomSpec(_StrictVisualModel):
    idx: int = Field(..., ge=0, le=512)
    element: str = Field(..., min_length=1, max_length=8)
    x: float = Field(..., ge=0.0, le=1.0)
    y: float = Field(..., ge=0.0, le=1.0)
    aromatic: bool = False
    charge: int = 0


class BondSpec(_StrictVisualModel):
    a: int = Field(..., ge=0, le=512)
    b: int = Field(..., ge=0, le=512)
    order: int = Field(default=1, ge=1, le=3)
    aromatic: bool = False


class MoleculeVisual(_StrictVisualModel):
    kind: Literal["molecule"] = "molecule"
    title: str = Field(..., min_length=1, max_length=140)
    smiles: str = Field(default="", max_length=500)
    formula: str = Field(default="", max_length=80)
    atoms: list[AtomSpec] = Field(default_factory=list, max_length=256)
    bonds: list[BondSpec] = Field(default_factory=list, max_length=512)
    alt_text: str = Field(..., min_length=1, max_length=500)

    @model_validator(mode="after")
    def _solve_smiles_if_needed(self) -> MoleculeVisual:
        if self.smiles and not self.atoms:
            from .chemistry import layout_smiles_2d

            solved = layout_smiles_2d(self.smiles)
            self.atoms = [
                AtomSpec(
                    idx=a.idx,
                    element=a.element,
                    x=a.x,
                    y=a.y,
                    aromatic=a.aromatic,
                    charge=a.charge,
                )
                for a in solved.atoms
            ]
            self.bonds = [
                BondSpec(a=b.a, b=b.b, order=b.order, aromatic=b.aromatic)
                for b in solved.bonds
            ]
            if not self.formula:
                self.formula = solved.formula
        return self


class Model3DPart(_StrictVisualModel):
    shape: Literal["cube", "sphere", "cylinder", "cone", "torus", "axes"] = "cube"
    label: str = Field(default="", max_length=48)
    position: tuple[float, float, float] = (0.0, 0.0, 0.0)
    scale: tuple[float, float, float] = (1.0, 1.0, 1.0)
    color_role: Literal["accent", "info", "good", "warn", "critical"] = "accent"


class Model3DVisual(_StrictVisualModel):
    kind: Literal["model"] = "model"
    title: str = Field(..., min_length=1, max_length=140)
    parts: list[Model3DPart] = Field(default_factory=list, max_length=48)
    yaw_deg: float = Field(default=32.0, ge=-180.0, le=180.0)
    pitch_deg: float = Field(default=22.0, ge=-90.0, le=90.0)
    wireframe: bool = False
    alt_text: str = Field(..., min_length=1, max_length=500)


class FlowNode(_StrictVisualModel):
    id: str = Field(..., min_length=1, max_length=40)
    label: str = Field(..., min_length=1, max_length=100)
    shape: Literal["rect", "decision", "start", "end", "io"] = "rect"
    status: Literal["normal", "active", "done", "warn", "failed"] = "normal"
    x: float | None = Field(default=None, ge=0.0, le=1.0)
    y: float | None = Field(default=None, ge=0.0, le=1.0)
    w: float | None = Field(default=None, gt=0.0, le=1.0)
    h: float | None = Field(default=None, gt=0.0, le=1.0)


class FlowVisual(_StrictVisualModel):
    kind: Literal["flow"] = "flow"
    title: str = Field(..., min_length=1, max_length=140)
    direction: Literal["TB", "LR", "BT", "RL"] = "TB"
    nodes: list[FlowNode] = Field(..., min_length=1, max_length=MAX_DIAGRAM_NODES)
    edges: list[DiagramEdge] = Field(default_factory=list, max_length=MAX_DIAGRAM_EDGES)
    routes: list[list[list[float]]] = Field(default_factory=list)
    alt_text: str = Field(..., min_length=1, max_length=500)

    @model_validator(mode="after")
    def _layout_flow(self) -> FlowVisual:
        node_ids = {n.id for n in self.nodes}
        for e in self.edges:
            if e.source not in node_ids or e.target not in node_ids:
                raise ValueError(f"Flow edge {e.source!r} -> {e.target!r} unknown")
        if any(n.x is None or n.y is None for n in self.nodes) or (self.edges and not self.routes):
            from .flow_layout import layout_layered_dag

            boxes, routes = layout_layered_dag(
                [n.id for n in self.nodes],
                [(e.source, e.target) for e in self.edges],
                direction=self.direction,
            )
            for node in self.nodes:
                if node.id in boxes:
                    b = boxes[node.id]
                    if node.x is None:
                        node.x = b.x
                    if node.y is None:
                        node.y = b.y
                    if node.w is None:
                        node.w = b.w
                    if node.h is None:
                        node.h = b.h
            if not self.routes:
                self.routes = [[[px, py] for px, py in r.points] for r in routes]
        return self


class MathPrimitiveSpec(_StrictVisualModel):
    kind: Literal["text", "line", "radical"]
    x: float
    y: float
    text: str = ""
    size: float = 1.0
    x2: float = 0.0
    y2: float = 0.0
    italic: bool = False


class MathVisual(_StrictVisualModel):
    kind: Literal["math"] = "math"
    title: str = Field(..., min_length=1, max_length=140)
    latex: str = Field(..., min_length=1, max_length=1000)
    unicode_preview: str = Field(default="", max_length=1000)
    steps: list[str] = Field(default_factory=list, max_length=16)
    primitives: list[MathPrimitiveSpec] = Field(default_factory=list)
    aspect_ratio: float = Field(default=3.0, ge=1.0, le=10.0)
    alt_text: str = Field(..., min_length=1, max_length=500)

    @model_validator(mode="after")
    def _solve_math(self) -> MathVisual:
        if not self.primitives or not self.unicode_preview:
            from .math_layout import layout_latex_math

            res = layout_latex_math(self.latex)
            if not self.unicode_preview:
                self.unicode_preview = res.unicode_preview
            if not self.primitives:
                self.primitives = [
                    MathPrimitiveSpec(
                        kind=p.kind,  # type: ignore[arg-type]
                        x=p.x,
                        y=p.y,
                        text=p.text,
                        size=p.size,
                        x2=p.x2,
                        y2=p.y2,
                        italic=p.italic,
                    )
                    for p in res.primitives
                ]
                self.aspect_ratio = res.aspect_ratio
        return self


class GeometryShapeSpec(_StrictVisualModel):
    kind: Literal["point", "segment", "polygon", "circle", "triangle", "angle"]
    points: list[list[float]] = Field(default_factory=list)
    sides: list[float] = Field(default_factory=list, max_length=3)
    radius: float = Field(default=0.0, ge=0.0)
    label: str = Field(default="", max_length=48)
    color_role: Literal["accent", "info", "good", "warn", "critical"] = "accent"


class GeometryPrimitiveNorm(_StrictVisualModel):
    kind: str
    coords: list[float] = Field(default_factory=list)
    label: str = ""
    color_role: str = "accent"


class GeometryVisual(_StrictVisualModel):
    kind: Literal["geometry"] = "geometry"
    title: str = Field(..., min_length=1, max_length=140)
    shapes: list[GeometryShapeSpec] = Field(default_factory=list, max_length=32)
    primitives: list[GeometryPrimitiveNorm] = Field(default_factory=list)
    alt_text: str = Field(..., min_length=1, max_length=500)

    @model_validator(mode="after")
    def _normalize_geometry(self) -> GeometryVisual:
        if self.shapes and not self.primitives:
            from .geo_map import normalize_geometry_primitives

            solved = normalize_geometry_primitives([s.model_dump() for s in self.shapes])
            self.primitives = [
                GeometryPrimitiveNorm(
                    kind=p.kind, coords=p.coords, label=p.label, color_role=p.color_role
                )
                for p in solved
            ]
        return self


class MapPin(_StrictVisualModel):
    label: str = Field(..., min_length=1, max_length=64)
    lat: float = Field(..., ge=-90.0, le=90.0)
    lon: float = Field(..., ge=-180.0, le=180.0)
    nx: float = Field(default=0.5, ge=0.0, le=1.0)
    ny: float = Field(default=0.5, ge=0.0, le=1.0)
    color_role: Literal["accent", "info", "good", "warn", "critical"] = "accent"


class MapVisual(_StrictVisualModel):
    kind: Literal["map"] = "map"
    title: str = Field(..., min_length=1, max_length=140)
    highlights: list[str] = Field(default_factory=list, max_length=24)
    pins: list[MapPin] = Field(default_factory=list, max_length=32)
    bbox: tuple[float, float, float, float] = (-180.0, -60.0, 180.0, 82.0)
    layers: list[dict[str, Any]] = Field(default_factory=list)
    alt_text: str = Field(..., min_length=1, max_length=500)

    @model_validator(mode="after")
    def _project_map(self) -> MapVisual:
        from .geo_map import project_base_map, project_lon_lat

        if not self.layers:
            self.layers = project_base_map(self.highlights, bbox=self.bbox)
        for pin in self.pins:
            px, py = project_lon_lat(pin.lon, pin.lat, bbox=self.bbox)
            pin.nx = px
            pin.ny = py
        return self


class QuizQuestion(_StrictVisualModel):
    prompt: str = Field(..., min_length=1, max_length=300)
    options: list[str] = Field(..., min_length=2, max_length=6)
    answer_index: int = Field(..., ge=0, le=5)
    explanation: str = Field(default="", max_length=300)

    @model_validator(mode="after")
    def _check_idx(self) -> QuizQuestion:
        if self.answer_index >= len(self.options):
            raise ValueError("QuizQuestion.answer_index out of range")
        return self


class QuizVisual(_StrictVisualModel):
    kind: Literal["quiz"] = "quiz"
    title: str = Field(..., min_length=1, max_length=140)
    questions: list[QuizQuestion] = Field(..., min_length=1, max_length=15)
    alt_text: str = Field(..., min_length=1, max_length=500)


class TicketVisual(_StrictVisualModel):
    kind: Literal["ticket"] = "ticket"
    title: str = Field(..., min_length=1, max_length=140)
    ticket_id: str = Field(default="TKT-001", max_length=48)
    status: Literal["open", "confirmed", "pending", "closed"] = "open"
    fields: list[MetricItem] = Field(default_factory=list, max_length=12)
    code: str = Field(default="", max_length=120)
    alt_text: str = Field(..., min_length=1, max_length=500)


class MedalVisual(_StrictVisualModel):
    kind: Literal["medal"] = "medal"
    title: str = Field(..., min_length=1, max_length=140)
    tier: Literal["gold", "silver", "bronze", "platinum"] = "gold"
    score: str = Field(default="", max_length=32)
    recipient: str = Field(default="", max_length=64)
    criteria: str = Field(default="", max_length=240)
    alt_text: str = Field(..., min_length=1, max_length=500)


VisualBlock = Annotated[
    CardVisual
    | TableVisual
    | ChecklistVisual
    | ChartVisual
    | DiagramVisual
    | CodePreviewVisual
    | AnnotationVisual
    | NoteVisual
    | MindmapVisual
    | ClipVisual
    | SourcesVisual
    | PhotoVisual
    | LegendVisual
    | TimelineVisual
    | MoleculeVisual
    | Model3DVisual
    | FlowVisual
    | MathVisual
    | GeometryVisual
    | MapVisual
    | QuizVisual
    | TicketVisual
    | MedalVisual,
    Field(discriminator="kind"),
]


class VisualPayload(_StrictVisualModel):
    """Top-level structured visual envelope emitted as `visual.rendered` and rendered in QML."""

    schema_version: Literal[1] = 1
    visual_id: str = Field(
        default_factory=lambda: f"vis-{uuid.uuid4().hex[:10]}", min_length=3, max_length=64
    )
    title: str = Field(..., min_length=1, max_length=160)
    summary: str = Field(default="", max_length=400)
    alt_text: str = Field(..., min_length=1, max_length=1000)
    fallback_markdown: str = Field(..., min_length=1, max_length=32000)
    theme_hint: Literal["auto", "dark", "light"] = "auto"
    blocks: list[VisualBlock] = Field(..., min_length=1, max_length=MAX_VISUAL_BLOCKS)
    metadata: dict[str, Any] = Field(default_factory=dict)

    @model_validator(mode="after")
    def _ensure_accessible_text(self) -> VisualPayload:
        if not self.alt_text.strip():
            raise ValueError("VisualPayload.alt_text cannot be blank")
        if not self.fallback_markdown.strip():
            raise ValueError("VisualPayload.fallback_markdown cannot be blank")
        return self
