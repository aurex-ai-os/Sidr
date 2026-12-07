"""Lightweight multi-format document parsers with stdlib Office/HTML/code fallbacks."""

from __future__ import annotations

import os
import re
import shutil
import subprocess
import tempfile
import xml.etree.ElementTree as ET
import zipfile
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

from ..research.extraction import extract_readable_content
from ..security.redaction import redact_secrets, scrubbed_subprocess_env

MAX_OFFICE_ZIP_UNCOMPRESSED_BYTES = 16 * 1024 * 1024
MAX_OCR_PDF_PAGES = 4
PDF_SUBPROCESS_TIMEOUT_S = 15.0

CODE_EXTENSIONS = frozenset(
    {
        ".py",
        ".pyi",
        ".js",
        ".jsx",
        ".ts",
        ".tsx",
        ".mjs",
        ".cjs",
        ".qml",
        ".sh",
        ".bash",
        ".zsh",
        ".fish",
        ".rs",
        ".go",
        ".c",
        ".cc",
        ".cpp",
        ".h",
        ".hpp",
        ".java",
        ".kt",
        ".rb",
        ".lua",
        ".sql",
        ".css",
        ".scss",
    }
)

TEXT_EXTENSIONS = frozenset(
    {
        ".txt",
        ".rst",
        ".log",
        ".csv",
        ".tsv",
        ".json",
        ".jsonl",
        ".yaml",
        ".yml",
        ".toml",
        ".ini",
        ".cfg",
        ".conf",
        ".xml",
    }
)

MARKDOWN_EXTENSIONS = frozenset({".md", ".markdown", ".mdx"})
HTML_EXTENSIONS = frozenset({".html", ".htm", ".xhtml"})
OFFICE_EXTENSIONS = frozenset({".docx", ".xlsx", ".pptx"})
PDF_EXTENSIONS = frozenset({".pdf"})

SUPPORTED_DOCUMENT_EXTENSIONS = (
    MARKDOWN_EXTENSIONS
    | TEXT_EXTENSIONS
    | HTML_EXTENSIONS
    | CODE_EXTENSIONS
    | OFFICE_EXTENSIONS
    | PDF_EXTENSIONS
)


class DocumentParseError(ValueError):
    """Raised when a document cannot be parsed safely or has an unsupported format."""


@dataclass(slots=True)
class ParsedDocument:
    """Normalized extracted document text and metadata."""

    ok: bool
    path: str
    title: str
    doc_type: str
    text: str
    parser_used: str = ""
    page_count: int = 1
    metadata: dict[str, Any] = field(default_factory=dict)
    warnings: list[str] = field(default_factory=list)
    error: str = ""


def _read_xml_safely(raw_bytes: bytes) -> ET.Element:
    decoded = raw_bytes.decode("utf-8", errors="replace")
    if "<!ENTITY" in decoded.upper() or "<!DOCTYPE" in decoded.upper():
        raise DocumentParseError("XML contains forbidden DOCTYPE/ENTITY declarations.")
    return ET.fromstring(raw_bytes)


def _open_safe_zip(path: Path) -> zipfile.ZipFile:
    zf = zipfile.ZipFile(path, "r")
    total_size = sum(info.file_size for info in zf.infolist())
    if total_size > MAX_OFFICE_ZIP_UNCOMPRESSED_BYTES:
        zf.close()
        raise DocumentParseError(
            f"Office archive uncompressed size ({total_size} bytes) exceeds limit."
        )
    return zf


def _parse_markdown(path: Path, raw_text: str) -> ParsedDocument:
    title = path.stem
    for line in raw_text.splitlines():
        stripped = line.strip()
        if stripped.startswith("# "):
            title = stripped[2:].strip() or title
            break
    cleaned = redact_secrets(raw_text.strip())
    return ParsedDocument(
        ok=True,
        path=str(path),
        title=redact_secrets(title),
        doc_type="markdown",
        text=cleaned,
        parser_used="stdlib-markdown",
    )


def _parse_text_or_code(path: Path, raw_text: str, *, is_code: bool) -> ParsedDocument:
    doc_type = f"code:{path.suffix.lstrip('.').lower()}" if is_code else "text"
    cleaned = redact_secrets(raw_text.strip())
    return ParsedDocument(
        ok=True,
        path=str(path),
        title=path.name,
        doc_type=doc_type,
        text=cleaned,
        parser_used="stdlib-text",
        metadata={"extension": path.suffix.lower()},
    )


def _parse_html(path: Path, raw_text: str) -> ParsedDocument:
    extracted = extract_readable_content(raw_text, url=path.as_uri())
    title = extracted.title if extracted.title and extracted.title != path.as_uri() else path.stem
    return ParsedDocument(
        ok=True,
        path=str(path),
        title=title,
        doc_type="html",
        text=extracted.text,
        parser_used="stdlib-html",
        metadata={
            "description": extracted.description,
            "published_at": extracted.published_at,
        },
    )


def _parse_docx(path: Path) -> ParsedDocument:
    warnings: list[str] = []
    try:
        import importlib

        docx = importlib.import_module("docx")
        document = docx.Document(str(path))
        parts: list[str] = [p.text for p in document.paragraphs if p.text.strip()]
        for tbl in document.tables:
            for row in tbl.rows:
                cells = [c.text.strip() for c in row.cells if c.text.strip()]
                if cells:
                    parts.append(" | ".join(cells))
        text = redact_secrets("\n\n".join(parts))
        return ParsedDocument(
            ok=True,
            path=str(path),
            title=path.stem,
            doc_type="docx",
            text=text,
            parser_used="python-docx",
        )
    except ImportError:
        pass
    except Exception as exc:
        warnings.append(f"python-docx failed ({exc}); using stdlib XML fallback")

    w_ns = "http://schemas.openxmlformats.org/wordprocessingml/2006/main"
    p_tag = f"{{{w_ns}}}p"
    t_tag = f"{{{w_ns}}}t"
    br_tag = f"{{{w_ns}}}br"
    tab_tag = f"{{{w_ns}}}tab"

    def _extract_word_xml(xml_bytes: bytes) -> list[str]:
        root = _read_xml_safely(xml_bytes)
        paragraphs: list[str] = []
        for para in root.iter(p_tag):
            buf: list[str] = []
            for elem in para.iter():
                if elem.tag == t_tag and elem.text:
                    buf.append(elem.text)
                elif elem.tag == tab_tag:
                    buf.append("\t")
                elif elem.tag == br_tag:
                    buf.append("\n")
            line = "".join(buf).strip()
            if line:
                paragraphs.append(line)
        return paragraphs

    all_paragraphs: list[str] = []
    with _open_safe_zip(path) as zf:
        names = set(zf.namelist())
        targets = [n for n in ("word/document.xml",) if n in names]
        targets.extend(sorted(n for n in names if re.match(r"^word/(?:header|footer)\d+\.xml$", n)))
        if "word/document.xml" not in names:
            raise DocumentParseError("Invalid DOCX: missing word/document.xml")
        for member in targets:
            all_paragraphs.extend(_extract_word_xml(zf.read(member)))

    return ParsedDocument(
        ok=True,
        path=str(path),
        title=path.stem,
        doc_type="docx",
        text=redact_secrets("\n\n".join(all_paragraphs)),
        parser_used="stdlib-docx-xml",
        warnings=warnings,
    )


def _col_sort_key(cell_ref: str) -> tuple[int, str]:
    letters = "".join(ch for ch in cell_ref if ch.isalpha()).upper()
    col_idx = 0
    for ch in letters:
        col_idx = col_idx * 26 + (ord(ch) - ord("A") + 1)
    return (col_idx, cell_ref)


def _parse_xlsx(path: Path) -> ParsedDocument:
    warnings: list[str] = []
    try:
        import importlib

        openpyxl = importlib.import_module("openpyxl")
        wb = openpyxl.load_workbook(str(path), read_only=True, data_only=True)
        sheets_txt: list[str] = []
        for sheet_name in wb.sheetnames:
            ws = wb[sheet_name]
            rows_txt: list[str] = []
            for row in ws.iter_rows(values_only=True):
                vals = [str(v).strip() for v in row if v is not None and str(v).strip()]
                if vals:
                    rows_txt.append(" | ".join(vals))
            if rows_txt:
                sheets_txt.append(f"## Sheet: {sheet_name}\n" + "\n".join(rows_txt))
        wb.close()
        return ParsedDocument(
            ok=True,
            path=str(path),
            title=path.stem,
            doc_type="xlsx",
            text=redact_secrets("\n\n".join(sheets_txt)),
            parser_used="openpyxl",
            page_count=max(1, len(sheets_txt)),
        )
    except ImportError:
        pass
    except Exception as exc:
        warnings.append(f"openpyxl failed ({exc}); using stdlib XML fallback")

    sections: list[str] = []
    with _open_safe_zip(path) as zf:
        names = set(zf.namelist())
        shared_strings: list[str] = []
        if "xl/sharedStrings.xml" in names:
            ss_root = _read_xml_safely(zf.read("xl/sharedStrings.xml"))
            for si in ss_root:
                if si.tag.endswith("}si") or si.tag == "si":
                    txt_bits = [
                        elem.text
                        for elem in si.iter()
                        if (elem.tag.endswith("}t") or elem.tag == "t") and elem.text
                    ]
                    shared_strings.append("".join(txt_bits))

        sheet_names: list[str] = []
        if "xl/workbook.xml" in names:
            wb_root = _read_xml_safely(zf.read("xl/workbook.xml"))
            for elem in wb_root.iter():
                if (elem.tag.endswith("}sheet") or elem.tag == "sheet") and elem.attrib.get("name"):
                    sheet_names.append(elem.attrib["name"])

        sheet_files = sorted(
            (n for n in names if re.match(r"^xl/worksheets/sheet\d+\.xml$", n)),
            key=lambda s: int(re.findall(r"\d+", s)[-1]),
        )
        if not sheet_files:
            raise DocumentParseError("Invalid XLSX: no worksheet XML files found")

        for idx, member in enumerate(sheet_files):
            label = sheet_names[idx] if idx < len(sheet_names) else f"Sheet{idx + 1}"
            ws_root = _read_xml_safely(zf.read(member))
            row_lines: list[str] = []
            for row_el in ws_root.iter():
                if not (row_el.tag.endswith("}row") or row_el.tag == "row"):
                    continue
                cells: list[tuple[tuple[int, str], str]] = []
                for c_el in row_el:
                    if not (c_el.tag.endswith("}c") or c_el.tag == "c"):
                        continue
                    c_type = c_el.attrib.get("t", "")
                    ref = c_el.attrib.get("r", "A1")
                    val_text = ""
                    if c_type == "inlineStr":
                        val_text = "".join(
                            el.text
                            for el in c_el.iter()
                            if (el.tag.endswith("}t") or el.tag == "t") and el.text
                        )
                    else:
                        v_node = next(
                            (
                                el
                                for el in c_el
                                if el.tag.endswith("}v") or el.tag == "v"
                            ),
                            None,
                        )
                        if v_node is not None and v_node.text is not None:
                            raw_v = v_node.text.strip()
                            if c_type == "s" and raw_v.isdigit():
                                ss_idx = int(raw_v)
                                val_text = (
                                    shared_strings[ss_idx]
                                    if 0 <= ss_idx < len(shared_strings)
                                    else raw_v
                                )
                            else:
                                val_text = raw_v
                    if val_text.strip():
                        cells.append((_col_sort_key(ref), val_text.strip()))
                if cells:
                    cells.sort(key=lambda pair: pair[0])
                    row_lines.append(" | ".join(val for _k, val in cells))
            if row_lines:
                sections.append(f"## Sheet: {label}\n" + "\n".join(row_lines))

    return ParsedDocument(
        ok=True,
        path=str(path),
        title=path.stem,
        doc_type="xlsx",
        text=redact_secrets("\n\n".join(sections)),
        parser_used="stdlib-xlsx-xml",
        page_count=max(1, len(sections)),
        warnings=warnings,
    )


def _parse_pptx(path: Path) -> ParsedDocument:
    warnings: list[str] = []
    try:
        import importlib

        pptx = importlib.import_module("pptx")
        prs = pptx.Presentation(str(path))
        slide_blocks: list[str] = []
        for idx, slide in enumerate(prs.slides, start=1):
            texts = [
                shape.text.strip()
                for shape in slide.shapes
                if hasattr(shape, "text") and isinstance(shape.text, str) and shape.text.strip()
            ]
            if texts:
                slide_blocks.append(f"## Slide {idx}\n" + "\n".join(texts))
        return ParsedDocument(
            ok=True,
            path=str(path),
            title=path.stem,
            doc_type="pptx",
            text=redact_secrets("\n\n".join(slide_blocks)),
            parser_used="python-pptx",
            page_count=max(1, len(prs.slides)),
        )
    except ImportError:
        pass
    except Exception as exc:
        warnings.append(f"python-pptx failed ({exc}); using stdlib XML fallback")

    slide_blocks = []
    with _open_safe_zip(path) as zf:
        names = set(zf.namelist())
        slide_files = sorted(
            (n for n in names if re.match(r"^ppt/slides/slide\d+\.xml$", n)),
            key=lambda s: int(re.findall(r"\d+", s)[-1]),
        )
        if not slide_files:
            raise DocumentParseError("Invalid PPTX: no ppt/slides/slide*.xml files found")

        for idx, member in enumerate(slide_files, start=1):
            root = _read_xml_safely(zf.read(member))
            lines: list[str] = []
            for p_el in root.iter():
                if not (p_el.tag.endswith("}p") or p_el.tag == "p"):
                    continue
                bits = [
                    t_el.text
                    for t_el in p_el.iter()
                    if (t_el.tag.endswith("}t") or t_el.tag == "t") and t_el.text
                ]
                joined = "".join(bits).strip()
                if joined:
                    lines.append(joined)
            if lines:
                slide_blocks.append(f"## Slide {idx}\n" + "\n".join(lines))

    return ParsedDocument(
        ok=True,
        path=str(path),
        title=path.stem,
        doc_type="pptx",
        text=redact_secrets("\n\n".join(slide_blocks)),
        parser_used="stdlib-pptx-xml",
        page_count=max(1, len(slide_files)),
        warnings=warnings,
    )


def _try_pdf_ocr(path: Path) -> tuple[str, list[str]]:
    pdftoppm_bin = shutil.which("pdftoppm")
    tesseract_bin = shutil.which("tesseract")
    if not pdftoppm_bin or not tesseract_bin:
        return ("", [])
    env = scrubbed_subprocess_env()
    warnings: list[str] = []
    pages_txt: list[str] = []
    with tempfile.TemporaryDirectory(prefix="sidr-pdf-ocr-") as tmp_dir:
        prefix = os.path.join(tmp_dir, "page")
        try:
            subprocess.run(
                [pdftoppm_bin, "-png", "-f", "1", "-l", str(MAX_OCR_PDF_PAGES), str(path), prefix],
                env=env,
                capture_output=True,
                text=True,
                timeout=PDF_SUBPROCESS_TIMEOUT_S,
                check=False,
            )
            pngs = sorted(Path(tmp_dir).glob("page*.png"))[:MAX_OCR_PDF_PAGES]
            for png in pngs:
                ocr = subprocess.run(
                    [tesseract_bin, str(png), "stdout", "--psm", "6"],
                    env=env,
                    capture_output=True,
                    text=True,
                    timeout=PDF_SUBPROCESS_TIMEOUT_S,
                    check=False,
                )
                if ocr.returncode == 0 and ocr.stdout.strip():
                    pages_txt.append(ocr.stdout.strip())
        except Exception as exc:
            warnings.append(f"PDF OCR fallback error: {exc}")
    return ("\n\n".join(pages_txt), warnings)


def _parse_pdf(path: Path) -> ParsedDocument:
    warnings: list[str] = []
    try:
        import importlib

        pypdf = importlib.import_module("pypdf")
        reader = pypdf.PdfReader(str(path))
        pages = [page.extract_text() or "" for page in reader.pages]
        joined = "\n\n".join(p.strip() for p in pages if p.strip())
        if joined:
            return ParsedDocument(
                ok=True,
                path=str(path),
                title=path.stem,
                doc_type="pdf",
                text=redact_secrets(joined),
                parser_used="pypdf",
                page_count=max(1, len(reader.pages)),
            )
        warnings.append("pypdf extracted empty text; trying pdftotext/OCR fallback")
    except ImportError:
        pass
    except Exception as exc:
        warnings.append(f"pypdf failed ({exc}); trying pdftotext fallback")

    pdftotext_bin = shutil.which("pdftotext")
    if pdftotext_bin:
        try:
            proc = subprocess.run(
                [pdftotext_bin, "-layout", str(path), "-"],
                env=scrubbed_subprocess_env(),
                capture_output=True,
                text=True,
                timeout=PDF_SUBPROCESS_TIMEOUT_S,
                check=False,
            )
            if proc.returncode == 0 and proc.stdout.strip():
                return ParsedDocument(
                    ok=True,
                    path=str(path),
                    title=path.stem,
                    doc_type="pdf",
                    text=redact_secrets(proc.stdout.strip()),
                    parser_used="pdftotext",
                    warnings=warnings,
                )
            warnings.append("pdftotext extracted no text; attempting optional OCR fallback")
        except Exception as exc:
            warnings.append(f"pdftotext failed ({exc})")
    else:
        warnings.append("pdftotext binary not found in PATH")

    ocr_text, ocr_warnings = _try_pdf_ocr(path)
    warnings.extend(ocr_warnings)
    if ocr_text.strip():
        return ParsedDocument(
            ok=True,
            path=str(path),
            title=path.stem,
            doc_type="pdf",
            text=redact_secrets(ocr_text.strip()),
            parser_used="pdftoppm+tesseract",
            warnings=warnings,
        )

    return ParsedDocument(
        ok=False,
        path=str(path),
        title=path.stem,
        doc_type="pdf",
        text="",
        parser_used="none",
        warnings=warnings,
        error=(
            "Unable to extract text from PDF: install pypdf or poppler (pdftotext), "
            "or pdftoppm+tesseract for scanned PDFs."
        ),
    )


def parse_document(path: Path) -> ParsedDocument:
    """Parse a local file into normalized `ParsedDocument` text cleanly and safely."""
    target = Path(path).expanduser()
    if not target.is_file():
        return ParsedDocument(
            ok=False,
            path=str(target),
            title=target.name,
            doc_type="unknown",
            text="",
            error=f"File does not exist: {target}",
        )

    suffix = target.suffix.lower()
    if suffix not in SUPPORTED_DOCUMENT_EXTENSIONS:
        return ParsedDocument(
            ok=False,
            path=str(target),
            title=target.name,
            doc_type="unsupported",
            text="",
            error=f"Unsupported document extension: {suffix or '(none)'}",
        )

    try:
        if suffix == ".pdf":
            return _parse_pdf(target)
        if suffix == ".docx":
            return _parse_docx(target)
        if suffix == ".xlsx":
            return _parse_xlsx(target)
        if suffix == ".pptx":
            return _parse_pptx(target)

        raw_bytes = target.read_bytes()
        if b"\x00" in raw_bytes[:4096]:
            return ParsedDocument(
                ok=False,
                path=str(target),
                title=target.name,
                doc_type="binary",
                text="",
                error="Binary NUL bytes detected in text document.",
            )
        raw_text = raw_bytes.decode("utf-8", errors="replace")
        if suffix in MARKDOWN_EXTENSIONS:
            return _parse_markdown(target, raw_text)
        if suffix in HTML_EXTENSIONS:
            return _parse_html(target, raw_text)
        return _parse_text_or_code(target, raw_text, is_code=(suffix in CODE_EXTENSIONS))
    except (OSError, zipfile.BadZipFile, ET.ParseError, DocumentParseError) as exc:
        return ParsedDocument(
            ok=False,
            path=str(target),
            title=target.name,
            doc_type=suffix.lstrip(".") or "unknown",
            text="",
            error=str(exc),
        )
