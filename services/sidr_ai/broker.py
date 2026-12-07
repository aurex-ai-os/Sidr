"""Backward-compatible SafetyBroker shim delegating to `sidr_ai.security`."""

from __future__ import annotations

from .security.approvals import (
    DEFAULT_APPROVAL_TTL_S,
    ApprovalStore,
    DeferredToolRequest,
    DeferredToolRequests,
    compute_request_digest,
)
from .security.audit import AuditLogger, EmergencyStopError, EmergencyStopLatch
from .security.broker import (
    DEFAULT_DATA_DIR,
    ApprovalStrictness,
    SafetyBroker,
    build_unified_diff,
)

__all__ = [
    "ApprovalStrictness",
    "ApprovalStore",
    "AuditLogger",
    "DEFAULT_APPROVAL_TTL_S",
    "DEFAULT_DATA_DIR",
    "DeferredToolRequest",
    "DeferredToolRequests",
    "EmergencyStopError",
    "EmergencyStopLatch",
    "SafetyBroker",
    "build_unified_diff",
    "compute_request_digest",
]
