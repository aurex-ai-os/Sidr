"""Clean-room LaTeX/ASCII math parser and normalized glyph-box layout engine."""

from __future__ import annotations

from dataclasses import dataclass, field


@dataclass(slots=True)
class MathPrimitive:
    """Positioned text glyph, fraction bar, or radical path inside normalized coordinates."""

    kind: str  # "text" | "line" | "radical"
    x: float
    y: float
    text: str = ""
    size: float = 1.0
    x2: float = 0.0
    y2: float = 0.0
    italic: bool = False


@dataclass(slots=True)
class MathLayoutResult:
    """Complete positioned math layout normalized into [0..1] x [0..1]."""

    expression: str
    unicode_preview: str
    primitives: list[MathPrimitive] = field(default_factory=list)
    aspect_ratio: float = 3.0


_GREEK_AND_SYMBOLS: dict[str, str] = {
    "alpha": "\u03b1",
    "beta": "\u03b2",
    "gamma": "\u03b3",
    "delta": "\u03b4",
    "epsilon": "\u03b5",
    "zeta": "\u03b6",
    "eta": "\u03b7",
    "theta": "\u03b8",
    "lambda": "\u03bb",
    "mu": "\u03bc",
    "nu": "\u03bd",
    "xi": "\u03be",
    "pi": "\u03c0",
    "rho": "\u03c1",
    "sigma": "\u03c3",
    "tau": "\u03c4",
    "phi": "\u03c6",
    "chi": "\u03c7",
    "psi": "\u03c8",
    "omega": "\u03c9",
    "Gamma": "\u0393",
    "Delta": "\u0394",
    "Theta": "\u0398",
    "Lambda": "\u039b",
    "Sigma": "\u03a3",
    "Phi": "\u03a6",
    "Psi": "\u03a8",
    "Omega": "\u03a9",
    "sum": "\u2211",
    "prod": "\u220f",
    "int": "\u222b",
    "infty": "\u221e",
    "partial": "\u2202",
    "nabla": "\u2207",
    "times": "\u00d7",
    "cdot": "\u00b7",
    "div": "\u00f7",
    "pm": "\u00b1",
    "mp": "\u2213",
    "leq": "\u2264",
    "geq": "\u2265",
    "neq": "\u2260",
    "approx": "\u2248",
    "equiv": "\u2261",
    "in": "\u2208",
    "notin": "\u2209",
    "subset": "\u2282",
    "subseteq": "\u2286",
    "cup": "\u222a",
    "cap": "\u2229",
    "forall": "\u2200",
    "exists": "\u2203",
    "to": "\u2192",
    "rightarrow": "\u2192",
    "leftarrow": "\u2190",
    "Rightarrow": "\u21d2",
    "Leftrightarrow": "\u21d4",
    "sin": "sin",
    "cos": "cos",
    "tan": "tan",
    "log": "log",
    "ln": "ln",
    "lim": "lim",
    "exp": "exp",
}


@dataclass(slots=True)
class _Box:
    w: float
    ascent: float
    descent: float
    items: list[MathPrimitive] = field(default_factory=list)
    preview: str = ""


class _Parser:
    def __init__(self, src: str) -> None:
        self.src = src.strip()
        self.pos = 0

    def _eof(self) -> bool:
        return self.pos >= len(self.src)

    def _skip_ws(self) -> None:
        while not self._eof() and self.src[self.pos].isspace():
            self.pos += 1

    def parse_expr(self, stop_at: str = "") -> _Box:
        boxes: list[_Box] = []
        while not self._eof():
            self._skip_ws()
            if self._eof():
                break
            ch = self.src[self.pos]
            if stop_at and ch in stop_at:
                break
            boxes.append(self._parse_scripted())
        return self._hstack(boxes)

    def _parse_group(self) -> _Box:
        self._skip_ws()
        if self._eof():
            return _Box(0.2, 0.5, 0.2)
        if self.src[self.pos] == "{":
            self.pos += 1
            inner = self.parse_expr(stop_at="}")
            if not self._eof() and self.src[self.pos] == "}":
                self.pos += 1
            return inner
        return self._parse_atom()

    def _parse_scripted(self) -> _Box:
        base = self._parse_atom()
        sup_b: _Box | None = None
        sub_b: _Box | None = None
        while not self._eof():
            self._skip_ws()
            if self._eof():
                break
            ch = self.src[self.pos]
            if ch == "^" and sup_b is None:
                self.pos += 1
                sup_b = self._scale_box(self._parse_group(), 0.65)
            elif ch == "_" and sub_b is None:
                self.pos += 1
                sub_b = self._scale_box(self._parse_group(), 0.65)
            else:
                break
        if sup_b is None and sub_b is None:
            return base
        items = list(base.items)
        sx = base.w + 0.08
        max_w = sx
        ascent = base.ascent
        descent = base.descent
        preview = base.preview
        if sup_b is not None:
            dy = -base.ascent * 0.55
            for it in sup_b.items:
                items.append(self._shift_item(it, sx, dy))
            max_w = max(max_w, sx + sup_b.w)
            ascent = max(ascent, base.ascent * 0.55 + sup_b.ascent)
            preview += f"^{sup_b.preview}"
        if sub_b is not None:
            dy = base.descent + sub_b.ascent * 0.45
            for it in sub_b.items:
                items.append(self._shift_item(it, sx, dy))
            max_w = max(max_w, sx + sub_b.w)
            descent = max(descent, base.descent + sub_b.ascent * 0.45 + sub_b.descent)
            preview += f"_{sub_b.preview}"
        return _Box(w=max_w, ascent=ascent, descent=descent, items=items, preview=preview)

    def _parse_atom(self) -> _Box:
        self._skip_ws()
        if self._eof():
            return _Box(0.2, 0.5, 0.2)
        ch = self.src[self.pos]
        if ch == "{":
            return self._parse_group()
        if ch == "\\":
            self.pos += 1
            start = self.pos
            while not self._eof() and self.src[self.pos].isalpha():
                self.pos += 1
            cmd = self.src[start : self.pos]
            if not cmd and not self._eof():
                cmd = self.src[self.pos]
                self.pos += 1
            if cmd == "frac":
                num = self._parse_group()
                den = self._parse_group()
                return self._build_frac(num, den)
            if cmd == "sqrt":
                if not self._eof() and self.src[self.pos] == "[":
                    self.pos += 1
                    _idx = self.parse_expr(stop_at="]")
                    if not self._eof() and self.src[self.pos] == "]":
                        self.pos += 1
                body = self._parse_group()
                return self._build_sqrt(body)
            if cmd in ("left", "right") and not self._eof():
                delim = self.src[self.pos]
                self.pos += 1
                if delim == ".":
                    return _Box(0.0, 0.5, 0.2)
                return self._text_box(delim, italic=False)
            if cmd == "text" or cmd == "mathrm":
                grp = self._parse_group()
                for it in grp.items:
                    it.italic = False
                return grp
            sym = _GREEK_AND_SYMBOLS.get(cmd, cmd)
            return self._text_box(sym, italic=(len(sym) == 1 and sym.isalpha()))

        # Read multi-digit number run or single operator/identifier char
        if ch.isdigit() or ch == ".":
            start = self.pos
            while not self._eof() and (self.src[self.pos].isdigit() or self.src[self.pos] == "."):
                self.pos += 1
            return self._text_box(self.src[start : self.pos], italic=False)

        self.pos += 1
        return self._text_box(ch, italic=ch.isalpha())

    def _text_box(self, txt: str, *, italic: bool) -> _Box:
        w = max(0.35, len(txt) * 0.55)
        return _Box(
            w=w,
            ascent=0.72,
            descent=0.22,
            items=[MathPrimitive(kind="text", x=0.0, y=0.0, text=txt, size=1.0, italic=italic)],
            preview=txt,
        )

    def _hstack(self, boxes: list[_Box]) -> _Box:
        if not boxes:
            return _Box(0.2, 0.5, 0.2)
        items: list[MathPrimitive] = []
        cx = 0.0
        ascent = 0.6
        descent = 0.2
        parts: list[str] = []
        for idx, b in enumerate(boxes):
            if idx > 0:
                cx += 0.12
            for it in b.items:
                items.append(self._shift_item(it, cx, 0.0))
            cx += b.w
            ascent = max(ascent, b.ascent)
            descent = max(descent, b.descent)
            if b.preview:
                parts.append(b.preview)
        return _Box(w=cx, ascent=ascent, descent=descent, items=items, preview=" ".join(parts))

    def _build_frac(self, num: _Box, den: _Box) -> _Box:
        snum = self._scale_box(num, 0.85)
        sden = self._scale_box(den, 0.85)
        width = max(snum.w, sden.w) + 0.3
        items: list[MathPrimitive] = []
        num_dx = (width - snum.w) * 0.5
        den_dx = (width - sden.w) * 0.5
        num_dy = -(0.28 + snum.descent)
        den_dy = 0.22 + sden.ascent
        for it in snum.items:
            items.append(self._shift_item(it, num_dx, num_dy))
        items.append(MathPrimitive(kind="line", x=0.04, y=-0.05, x2=width - 0.04, y2=-0.05))
        for it in sden.items:
            items.append(self._shift_item(it, den_dx, den_dy))
        ascent = 0.28 + snum.descent + snum.ascent
        descent = 0.22 + sden.ascent + sden.descent
        return _Box(
            w=width,
            ascent=ascent,
            descent=descent,
            items=items,
            preview=f"({num.preview})/({den.preview})",
        )

    def _build_sqrt(self, body: _Box) -> _Box:
        pad = 0.55
        width = body.w + pad + 0.15
        top_y = -(body.ascent + 0.14)
        bot_y = body.descent * 0.5
        items: list[MathPrimitive] = [
            MathPrimitive(
                kind="radical",
                x=0.05,
                y=0.0,
                x2=width - 0.04,
                y2=top_y,
                size=bot_y,
            )
        ]
        for it in body.items:
            items.append(self._shift_item(it, pad, 0.0))
        return _Box(
            w=width,
            ascent=body.ascent + 0.2,
            descent=body.descent,
            items=items,
            preview=f"\u221a({body.preview})",
        )

    @staticmethod
    def _scale_box(box: _Box, factor: float) -> _Box:
        scaled = [
            MathPrimitive(
                kind=it.kind,
                x=it.x * factor,
                y=it.y * factor,
                text=it.text,
                size=it.size * factor,
                x2=it.x2 * factor,
                y2=it.y2 * factor,
                italic=it.italic,
            )
            for it in box.items
        ]
        return _Box(
            w=box.w * factor,
            ascent=box.ascent * factor,
            descent=box.descent * factor,
            items=scaled,
            preview=box.preview,
        )

    @staticmethod
    def _shift_item(it: MathPrimitive, dx: float, dy: float) -> MathPrimitive:
        return MathPrimitive(
            kind=it.kind,
            x=it.x + dx,
            y=it.y + dy,
            text=it.text,
            size=it.size,
            x2=it.x2 + dx,
            y2=it.y2 + dy,
            italic=it.italic,
        )


def layout_latex_math(expression: str) -> MathLayoutResult:
    """Parse LaTeX math into normalized [0.06..0.94] primitives for QML Canvas or SVG."""
    src = (expression or "").strip().strip("$")
    if not src:
        return MathLayoutResult(expression="", unicode_preview="")
    box = _Parser(src).parse_expr()
    total_w = max(0.6, box.w)
    total_h = max(0.8, box.ascent + box.descent)
    sx = 0.86 / total_w
    sy = 0.78 / total_h
    scale = min(sx, sy)
    off_x = 0.5 - (total_w * scale) * 0.5
    baseline_y = 0.5 + ((box.ascent - box.descent) * 0.5) * scale

    norm_items: list[MathPrimitive] = []
    for it in box.items:
        norm_items.append(
            MathPrimitive(
                kind=it.kind,
                x=round(off_x + it.x * scale, 4),
                y=round(baseline_y + it.y * scale, 4),
                text=it.text,
                size=round(it.size, 3),
                x2=round(off_x + it.x2 * scale, 4),
                y2=round(baseline_y + it.y2 * scale, 4),
                italic=it.italic,
            )
        )
    aspect = max(1.4, min(6.0, round((total_w / total_h) * 1.15, 2)))
    return MathLayoutResult(
        expression=src,
        unicode_preview=box.preview or src,
        primitives=norm_items,
        aspect_ratio=aspect,
    )
