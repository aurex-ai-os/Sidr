"""Clean-room SMILES parser, valence calculator & deterministic 2D molecular layout solver."""

from __future__ import annotations

import math
from dataclasses import dataclass, field


@dataclass(slots=True)
class ChemAtom:
    """Resolved 2D atom vertex inside normalized [0..1] molecule canvas coordinates."""

    idx: int
    element: str
    aromatic: bool = False
    charge: int = 0
    x: float = 0.5
    y: float = 0.5


@dataclass(slots=True)
class ChemBond:
    """Typed covalent bond connecting two atom indices."""

    a: int
    b: int
    order: int = 1  # 1 | 2 | 3
    aromatic: bool = False


@dataclass(slots=True)
class MoleculeLayout:
    """Complete 2D molecular graph and formula summary."""

    smiles: str
    atoms: list[ChemAtom] = field(default_factory=list)
    bonds: list[ChemBond] = field(default_factory=list)
    formula: str = ""


_TWO_CHAR_ELEMENTS = ("Br", "Cl", "Si", "Na", "Mg", "Ca", "Fe", "Zn", "Al", "Se", "Li")
_AROMATIC_SET = frozenset({"b", "c", "n", "o", "p", "s"})
_VALENCE_MAP: dict[str, int] = {
    "B": 3, "C": 4, "N": 3, "O": 2, "P": 3, "S": 2, "F": 1, "Cl": 1, "Br": 1, "I": 1
}


def _parse_smiles_graph(smiles: str) -> tuple[list[ChemAtom], list[ChemBond]]:
    s = (smiles or "").strip()
    atoms: list[ChemAtom] = []
    bonds: list[ChemBond] = []
    branch_stack: list[int] = []
    ring_anchors: dict[str, tuple[int, int]] = {}
    prev_atom: int | None = None
    next_bond_order = 1
    next_aromatic = False

    i = 0
    n = len(s)
    while i < n:
        ch = s[i]
        if ch.isspace():
            i += 1
            continue
        if ch == "(":
            if prev_atom is not None:
                branch_stack.append(prev_atom)
            i += 1
            continue
        if ch == ")":
            if branch_stack:
                prev_atom = branch_stack.pop()
            next_bond_order = 1
            next_aromatic = False
            i += 1
            continue
        if ch == "-":
            next_bond_order = 1
            next_aromatic = False
            i += 1
            continue
        if ch == "=":
            next_bond_order = 2
            next_aromatic = False
            i += 1
            continue
        if ch == "#":
            next_bond_order = 3
            next_aromatic = False
            i += 1
            continue
        if ch == ":":
            next_bond_order = 1
            next_aromatic = True
            i += 1
            continue
        if ch in ("/", "\\", "."):
            if ch == ".":
                prev_atom = None
            next_bond_order = 1
            next_aromatic = False
            i += 1
            continue

        # Ring closure digit or %NN
        if ch.isdigit() or (ch == "%" and i + 2 < n and s[i + 1 : i + 3].isdigit()):
            key = ch if ch.isdigit() else s[i + 1 : i + 3]
            step = 1 if ch.isdigit() else 3
            if prev_atom is not None:
                if key in ring_anchors:
                    other, saved_order = ring_anchors.pop(key)
                    if other != prev_atom:
                        arom = next_aromatic or (
                            atoms[other].aromatic and atoms[prev_atom].aromatic
                        )
                        bonds.append(
                            ChemBond(
                                a=other,
                                b=prev_atom,
                                order=max(saved_order, next_bond_order),
                                aromatic=arom,
                            )
                        )
                else:
                    ring_anchors[key] = (prev_atom, next_bond_order)
            next_bond_order = 1
            next_aromatic = False
            i += step
            continue

        # Bracket atom [Fe+2], [NH4+], [13C], etc.
        if ch == "[":
            end = s.find("]", i + 1)
            if end == -1:
                i += 1
                continue
            inner = s[i + 1 : end]
            idx_c = 0
            while idx_c < len(inner) and inner[idx_c].isdigit():
                idx_c += 1
            elem = ""
            if idx_c < len(inner) and inner[idx_c].isalpha():
                elem = inner[idx_c]
                if idx_c + 1 < len(inner) and inner[idx_c + 1].islower():
                    elem += inner[idx_c + 1]
            elem_norm = (elem or "C").capitalize()
            charge = 0
            if "+" in inner:
                charge = 1
            elif "-" in inner:
                charge = -1
            atom_idx = len(atoms)
            atoms.append(
                ChemAtom(
                    idx=atom_idx,
                    element=elem_norm,
                    aromatic=bool(elem and elem[0].islower()),
                    charge=charge,
                )
            )
            if prev_atom is not None:
                bonds.append(
                    ChemBond(
                        a=prev_atom,
                        b=atom_idx,
                        order=next_bond_order,
                        aromatic=next_aromatic
                        or (atoms[prev_atom].aromatic and atoms[-1].aromatic),
                    )
                )
            prev_atom = atom_idx
            next_bond_order = 1
            next_aromatic = False
            i = end + 1
            continue

        # Two-char organic/inorganic elements
        matched = False
        for sym in _TWO_CHAR_ELEMENTS:
            if s.startswith(sym, i):
                atom_idx = len(atoms)
                atoms.append(ChemAtom(idx=atom_idx, element=sym))
                if prev_atom is not None:
                    bonds.append(
                        ChemBond(
                            a=prev_atom,
                            b=atom_idx,
                            order=next_bond_order,
                            aromatic=next_aromatic,
                        )
                    )
                prev_atom = atom_idx
                next_bond_order = 1
                next_aromatic = False
                i += len(sym)
                matched = True
                break
        if matched:
            continue

        # Single-char uppercase or lowercase aromatic atom
        if ch.isalpha():
            arom = ch in _AROMATIC_SET
            elem = ch.upper()
            atom_idx = len(atoms)
            atoms.append(ChemAtom(idx=atom_idx, element=elem, aromatic=arom))
            if prev_atom is not None:
                bonds.append(
                    ChemBond(
                        a=prev_atom,
                        b=atom_idx,
                        order=next_bond_order,
                        aromatic=next_aromatic or (atoms[prev_atom].aromatic and arom),
                    )
                )
            prev_atom = atom_idx
            next_bond_order = 1
            next_aromatic = False
            i += 1
            continue

        i += 1

    return atoms, bonds


def _compute_formula(atoms: list[ChemAtom], bonds: list[ChemBond]) -> str:
    if not atoms:
        return ""
    bond_sum = [0] * len(atoms)
    for b in bonds:
        eff = max(1, b.order) if not b.aromatic else 1
        bond_sum[b.a] += eff
        bond_sum[b.b] += eff
    arom_bonus = [1 if a.aromatic else 0 for a in atoms]
    counts: dict[str, int] = {}
    implicit_h = 0
    for idx, atom in enumerate(atoms):
        counts[atom.element] = counts.get(atom.element, 0) + 1
        val = _VALENCE_MAP.get(atom.element)
        if val is not None:
            rem = val - bond_sum[idx] - arom_bonus[idx] + atom.charge
            if rem > 0:
                implicit_h += rem
    if implicit_h > 0:
        counts["H"] = counts.get("H", 0) + implicit_h

    ordered: list[str] = []
    if "C" in counts:
        ordered.append(f"C{counts['C'] if counts['C'] > 1 else ''}")
    if "H" in counts:
        ordered.append(f"H{counts['H'] if counts['H'] > 1 else ''}")
    for el in sorted(k for k in counts if k not in ("C", "H")):
        ordered.append(f"{el}{counts[el] if counts[el] > 1 else ''}")
    return "".join(ordered)


def layout_smiles_2d(smiles: str) -> MoleculeLayout:
    """Parse SMILES and compute clean 2D coordinates normalized into [0.1, 0.9]."""
    atoms, bonds = _parse_smiles_graph(smiles)
    n = len(atoms)
    if n == 0:
        return MoleculeLayout(smiles=smiles, atoms=[], bonds=[], formula="")
    if n == 1:
        atoms[0].x = 0.5
        atoms[0].y = 0.5
        return MoleculeLayout(
            smiles=smiles,
            atoms=atoms,
            bonds=bonds,
            formula=_compute_formula(atoms, bonds),
        )

    adj: list[list[int]] = [[] for _ in range(n)]
    for b in bonds:
        adj[b.a].append(b.b)
        adj[b.b].append(b.a)

    # Initial deterministic radial-tree placement (BFS avoids initial coordinate collapse)
    pos_x = [0.0] * n
    pos_y = [0.0] * n
    visited = [False] * n
    queue: list[tuple[int, float, int]] = [(0, 0.0, 0)]
    visited[0] = True
    while queue:
        cur, angle, _parent = queue.pop(0)
        nbrs = [nb for nb in adj[cur] if not visited[nb]]
        if not nbrs:
            continue
        span = 2.0 * math.pi if cur == 0 else (2.0 * math.pi / 3.0)
        start_a = angle - span * 0.5 + (span / (len(nbrs) + 1)) if cur > 0 else 0.0
        for idx_k, nb in enumerate(nbrs):
            a_nb = (
                (2.0 * math.pi * idx_k) / max(1, len(nbrs))
                if cur == 0
                else start_a + idx_k * (span / max(1, len(nbrs)))
            )
            pos_x[nb] = pos_x[cur] + math.cos(a_nb)
            pos_y[nb] = pos_y[cur] + math.sin(a_nb)
            visited[nb] = True
            queue.append((nb, a_nb, cur))

    # Disconnected fragments fallback
    off_x = 0.0
    for idx in range(n):
        if not visited[idx]:
            off_x += 2.2
            pos_x[idx] = off_x
            pos_y[idx] = 0.0

    # Deterministic spring-electrical relaxation toward target bond length 1.0
    for _ in range(60):
        fx = [0.0] * n
        fy = [0.0] * n
        # All-pairs short-range repulsion
        for i in range(n):
            for j in range(i + 1, n):
                dx = pos_x[i] - pos_x[j]
                dy = pos_y[i] - pos_y[j]
                d2 = dx * dx + dy * dy + 0.04
                dist = math.sqrt(d2)
                rep = 0.35 / d2
                ux, uy = dx / dist, dy / dist
                fx[i] += ux * rep
                fy[i] += uy * rep
                fx[j] -= ux * rep
                fy[j] -= uy * rep
        # Bond springs
        for b in bonds:
            dx = pos_x[b.b] - pos_x[b.a]
            dy = pos_y[b.b] - pos_y[b.a]
            dist = max(0.05, math.hypot(dx, dy))
            stretch = (dist - 1.0) * 0.45
            ux, uy = dx / dist, dy / dist
            fx[b.a] += ux * stretch
            fy[b.a] += uy * stretch
            fx[b.b] -= ux * stretch
            fy[b.b] -= uy * stretch
        for i in range(n):
            step_x = max(-0.25, min(0.25, fx[i] * 0.25))
            step_y = max(-0.25, min(0.25, fy[i] * 0.25))
            pos_x[i] += step_x
            pos_y[i] += step_y

    # Normalize safely into [0.12, 0.88] preserving aspect ratio
    min_x, max_x = min(pos_x), max(pos_x)
    min_y, max_y = min(pos_y), max(pos_y)
    span_x = max(1e-6, max_x - min_x)
    span_y = max(1e-6, max_y - min_y)
    scale = 0.76 / max(span_x, span_y, 1.0)
    cx = 0.5 * (min_x + max_x)
    cy = 0.5 * (min_y + max_y)
    for i, atom in enumerate(atoms):
        atom.x = round(max(0.08, min(0.92, 0.5 + (pos_x[i] - cx) * scale)), 4)
        atom.y = round(max(0.08, min(0.92, 0.5 + (pos_y[i] - cy) * scale)), 4)

    return MoleculeLayout(
        smiles=smiles,
        atoms=atoms,
        bonds=bonds,
        formula=_compute_formula(atoms, bonds),
    )
