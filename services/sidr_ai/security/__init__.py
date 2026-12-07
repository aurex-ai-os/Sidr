"""Hardened Sidr AI security subsystem: paths, redaction, HMAC approvals, sandbox & audit."""

from .approvals import (
    DEFAULT_APPROVAL_TTL_S,
    ApprovalStore,
    DeferredToolRequest,
    DeferredToolRequests,
    compute_request_digest,
    load_or_create_hmac_key,
)
from .audit import AuditLogger, EmergencyStopError, EmergencyStopLatch
from .broker import (
    DEFAULT_DATA_DIR,
    ApprovalStrictness,
    SafetyBroker,
    build_unified_diff,
)
from .paths import (
    STRICT_BLOCKED_SYSTEM_FILES,
    STRICT_BLOCKED_SYSTEM_ROOTS,
    SYSTEM_PROTECTED_ROOTS,
    PathPolicy,
    PathResolution,
)
from .redaction import (
    extract_secrets_from_env_file,
    redact_payload,
    redact_secrets,
    scrubbed_subprocess_env,
)
from .sandbox import (
    SandboxedShellExecutor,
    SandboxRunResult,
    ShellInspectionResult,
    inspect_shell_command,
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
    "PathPolicy",
    "PathResolution",
    "STRICT_BLOCKED_SYSTEM_FILES",
    "STRICT_BLOCKED_SYSTEM_ROOTS",
    "SYSTEM_PROTECTED_ROOTS",
    "SafetyBroker",
    "SandboxRunResult",
    "SandboxedShellExecutor",
    "ShellInspectionResult",
    "build_unified_diff",
    "compute_request_digest",
    "extract_secrets_from_env_file",
    "inspect_shell_command",
    "load_or_create_hmac_key",
    "redact_payload",
    "redact_secrets",
    "scrubbed_subprocess_env",
]
