"""Lightweight local Document Intelligence (parsers, policy ingestion & FTS5 indexing)."""

from .indexing import (
    DocumentIndexStore,
    DocumentSearchHit,
    IndexedDocumentRecord,
    default_documents_db_path,
)
from .ingestion import (
    DEFAULT_CHUNK_CHARS,
    DEFAULT_CHUNK_OVERLAP_CHARS,
    DEFAULT_EXCLUDED_GLOBS,
    DocumentChunk,
    IngestionScanResult,
    SkippedDocument,
    chunk_document,
    discover_documents_for_ingestion,
    validate_document_for_ingestion,
)
from .parsers import (
    SUPPORTED_DOCUMENT_EXTENSIONS,
    DocumentParseError,
    ParsedDocument,
    parse_document,
)

__all__ = [
    "DEFAULT_CHUNK_CHARS",
    "DEFAULT_CHUNK_OVERLAP_CHARS",
    "DEFAULT_EXCLUDED_GLOBS",
    "DocumentChunk",
    "DocumentIndexStore",
    "DocumentParseError",
    "DocumentSearchHit",
    "IndexedDocumentRecord",
    "IngestionScanResult",
    "ParsedDocument",
    "SUPPORTED_DOCUMENT_EXTENSIONS",
    "SkippedDocument",
    "chunk_document",
    "default_documents_db_path",
    "discover_documents_for_ingestion",
    "parse_document",
    "validate_document_for_ingestion",
]
