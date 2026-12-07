"""Clean-room layered DAG & radial mindmap layout algorithms returning [0..1] geometry."""

from __future__ import annotations

import math
from dataclasses import dataclass, field


@dataclass(slots=True)
class LayoutNodeBox:
    """Positioned node box inside normalized [0..1] canvas coordinates."""

    id: str
    layer: int
    order: int
    x: float
    y: float
    w: float
    h: float


@dataclass(slots=True)
class LayoutEdgeRoute:
    """Routed directed edge between two laid-out node centers."""

    source: str
    target: str
    points: list[tuple[float, float]] = field(default_factory=list)


def layout_layered_dag(
    node_ids: list[str],
    edges: list[tuple[str, str]],
    *,
    direction: str = "TB",
) -> tuple[dict[str, LayoutNodeBox], list[LayoutEdgeRoute]]:
    """Compute layered DAG coordinates with DFS cycle breaking & median crossing reduction."""
    if not node_ids:
        return {}, []
    id_set = set(node_ids)
    adj: dict[str, list[str]] = {nid: [] for nid in node_ids}
    valid_edges: list[tuple[str, str]] = []
    for src, dst in edges:
        if src in id_set and dst in id_set and src != dst:
            adj[src].append(dst)
            valid_edges.append((src, dst))

    # 1. Break back-edges with DFS coloring so cyclic flowcharts still lay out cleanly.
    state: dict[str, int] = {nid: 0 for nid in node_ids}
    dag_adj: dict[str, list[str]] = {nid: [] for nid in node_ids}
    for root in node_ids:
        if state[root] != 0:
            continue
        stack: list[tuple[str, int]] = [(root, 0)]
        state[root] = 1
        while stack:
            u, idx = stack[-1]
            nbrs = adj[u]
            if idx >= len(nbrs):
                state[u] = 2
                stack.pop()
                continue
            stack[-1] = (u, idx + 1)
            v = nbrs[idx]
            if state[v] == 1:
                continue  # Back edge dropped from topological layer computation
            dag_adj[u].append(v)
            if state[v] == 0:
                state[v] = 1
                stack.append((v, 0))

    # 2. Longest-path layer assignment via Kahn topological pass
    indeg: dict[str, int] = {nid: 0 for nid in node_ids}
    for _u, dsts in dag_adj.items():
        for v in dsts:
            indeg[v] += 1
    q = [nid for nid in node_ids if indeg[nid] == 0]
    layer_of: dict[str, int] = {nid: 0 for nid in node_ids}
    topo: list[str] = []
    while q:
        u = q.pop(0)
        topo.append(u)
        for v in dag_adj[u]:
            layer_of[v] = max(layer_of[v], layer_of[u] + 1)
            indeg[v] -= 1
            if indeg[v] == 0:
                q.append(v)

    max_layer = max(layer_of.values(), default=0)
    layers: list[list[str]] = [[] for _ in range(max_layer + 1)]
    for nid in node_ids:
        layers[layer_of[nid]].append(nid)

    # 3. 4-pass barycenter sweep to minimize edge crossings within layers
    rev_adj: dict[str, list[str]] = {nid: [] for nid in node_ids}
    for _u, dsts in dag_adj.items():
        for v in dsts:
            rev_adj[v].append(u)

    def _index_map() -> dict[str, int]:
        pos: dict[str, int] = {}
        for lyr in layers:
            for idx, nid in enumerate(lyr):
                pos[nid] = idx
        return pos

    for _ in range(4):
        pos = _index_map()
        for l_idx in range(1, len(layers)):
            layers[l_idx].sort(
                key=lambda nid: (
                    sum(pos[p] for p in rev_adj[nid]) / len(rev_adj[nid])
                    if rev_adj[nid]
                    else float(pos[nid])
                )
            )
        pos = _index_map()
        for l_idx in range(len(layers) - 2, -1, -1):
            layers[l_idx].sort(
                key=lambda nid: (
                    sum(pos[c] for c in dag_adj[nid]) / len(dag_adj[nid])
                    if dag_adj[nid]
                    else float(pos[nid])
                )
            )

    # 4. Normalize node rects and orthogonal/mid-point edge routes into [0..1]
    horiz = direction.upper() in ("LR", "RL")
    num_layers = max(1, len(layers))
    max_cols = max((len(lyr) for lyr in layers), default=1)
    box_w = min(0.24, 0.72 / max(1, max_cols if not horiz else num_layers))
    box_h = min(0.14, 0.68 / max(1, num_layers if not horiz else max_cols))

    boxes: dict[str, LayoutNodeBox] = {}
    for l_idx, lyr in enumerate(layers):
        layer_frac = (l_idx + 0.5) / num_layers
        if direction.upper() in ("BT", "RL"):
            layer_frac = 1.0 - layer_frac
        col_n = max(1, len(lyr))
        for c_idx, nid in enumerate(lyr):
            col_frac = (c_idx + 0.5) / col_n
            cx = layer_frac if horiz else col_frac
            cy = col_frac if horiz else layer_frac
            boxes[nid] = LayoutNodeBox(
                id=nid,
                layer=l_idx,
                order=c_idx,
                x=round(max(0.02, min(0.98 - box_w, cx - box_w * 0.5)), 4),
                y=round(max(0.02, min(0.98 - box_h, cy - box_h * 0.5)), 4),
                w=round(box_w, 4),
                h=round(box_h, 4),
            )

    routes: list[LayoutEdgeRoute] = []
    for src, dst in valid_edges:
        sb = boxes[src]
        db = boxes[dst]
        sx, sy = sb.x + sb.w * 0.5, sb.y + sb.h * 0.5
        dx, dy = db.x + db.w * 0.5, db.y + db.h * 0.5
        mid_x, mid_y = (sx + dx) * 0.5, (sy + dy) * 0.5
        routes.append(
            LayoutEdgeRoute(
                source=src,
                target=dst,
                points=[
                    (round(sx, 4), round(sy, 4)),
                    (round(mid_x, 4), round(mid_y, 4)),
                    (round(dx, 4), round(dy, 4)),
                ],
            )
        )
    return boxes, routes


def layout_radial_tree(
    node_ids: list[str],
    edges: list[tuple[str, str]],
    *,
    root_id: str | None = None,
) -> dict[str, tuple[float, float, int]]:
    """Assign normalized [0.1..0.9] radial (x, y, depth) coordinates for hierarchical mindmaps."""
    if not node_ids:
        return {}
    id_set = set(node_ids)
    root = root_id if root_id in id_set else node_ids[0]
    children: dict[str, list[str]] = {nid: [] for nid in node_ids}
    seen_child: set[str] = {root}
    for src, dst in edges:
        if src in id_set and dst in id_set and dst not in seen_child:
            children[src].append(dst)
            seen_child.add(dst)

    depth_of: dict[str, int] = {root: 0}
    queue = [root]
    while queue:
        u = queue.pop(0)
        for v in children[u]:
            depth_of[v] = depth_of[u] + 1
            queue.append(v)

    coords: dict[str, tuple[float, float, int]] = {root: (0.5, 0.5, 0)}
    max_depth = max(depth_of.values(), default=1)
    ring_step = 0.36 / max(1, max_depth)

    def _assign(u: str, a_start: float, a_end: float) -> None:
        kids = children[u]
        if not kids:
            return
        span = a_end - a_start
        per = span / len(kids)
        for idx, v in enumerate(kids):
            va0 = a_start + idx * per
            va1 = va0 + per
            ang = 0.5 * (va0 + va1)
            r = min(0.42, depth_of[v] * ring_step)
            vx = round(0.5 + r * math.cos(ang), 4)
            vy = round(0.5 + r * math.sin(ang), 4)
            coords[v] = (vx, vy, depth_of[v])
            _assign(v, va0, va1)

    _assign(root, 0.0, 2.0 * math.pi)
    for idx, nid in enumerate(node_ids):
        if nid not in coords:
            ang = (2.0 * math.pi * idx) / max(1, len(node_ids))
            coords[nid] = (
                round(0.5 + 0.4 * math.cos(ang), 4),
                round(0.5 + 0.4 * math.sin(ang), 4),
                1,
            )
    return coords
