"""Typed tool schemas, context, and specification models for Sidr ToolRegistry."""

from __future__ import annotations

from collections.abc import Callable
from dataclasses import dataclass
from pathlib import Path
from typing import TYPE_CHECKING, Any, Literal

from pydantic import BaseModel, ConfigDict, Field

from ai_shell.config import ActionTier, ComputerUseConfig, ResearchConfig

if TYPE_CHECKING:
    from sidr_ai.providers.capabilities import ModelCapabilities
    from sidr_ai.security.paths import PathPolicy
    from sidr_ai.security.sandbox import SandboxedShellExecutor


@dataclass(slots=True)
class ToolExecutionContext:
    """Validated runtime environment injected by SafetyBroker into tool handlers."""

    path_policy: PathPolicy
    shell_executor: SandboxedShellExecutor
    create_snapshot: Callable[[Path], Path | None]
    collect_diagnostics: Callable[[], dict[str, Any]]
    working_dir: Path
    computer_use_config: ComputerUseConfig | None = None
    research_config: ResearchConfig | None = None
    local_only: bool = True
    data_dir: Path | None = None
    extra_secrets: tuple[str, ...] = ()
    allowed_project_roots: tuple[str, ...] = ()
    is_emergency_stopped: Callable[[], bool] | None = None
    model_capabilities: ModelCapabilities | None = None
    emit_event: Callable[..., Any] | None = None
    preapproved: bool = False


ToolRiskClassifier = Callable[[dict[str, Any], ToolExecutionContext], ActionTier]
ToolHandler = Callable[[dict[str, Any], ToolExecutionContext], dict[str, Any]]


@dataclass(frozen=True, slots=True)
class ToolSpec:
    """Declarative specification for a single registered Sidr tool."""

    name: str
    description: str
    category: str
    parameters_model: type[BaseModel]
    default_tier: ActionTier
    handler: ToolHandler
    risk_classifier: ToolRiskClassifier | None = None
    read_only: bool = False


class SystemDiagnosticsArgs(BaseModel):
    """Arguments schema for `system_diagnostics`."""

    model_config = ConfigDict(extra="forbid")


class ReadFileArgs(BaseModel):
    """Arguments schema for `read_file`."""

    model_config = ConfigDict(extra="forbid")
    path: str = Field(min_length=1, description="File path to read")


class WriteFileArgs(BaseModel):
    """Arguments schema for `write_file`."""

    model_config = ConfigDict(extra="forbid")
    path: str = Field(min_length=1, description="Target file path")
    content: str = Field(description="UTF-8 content to write")


class EditFileArgs(BaseModel):
    """Arguments schema for `edit_file`."""

    model_config = ConfigDict(extra="forbid")
    path: str = Field(min_length=1, description="Target file path")
    target: str = Field(min_length=1, description="Exact target substring to replace")
    replacement: str = Field(description="Replacement string")


class CodeEvalArgs(BaseModel):
    """Arguments schema for `code_eval`."""

    model_config = ConfigDict(extra="forbid")
    expression: str = Field(min_length=1, description="Restricted pure-Python expression")


class RunShellArgs(BaseModel):
    """Arguments schema for `run_shell`."""

    model_config = ConfigDict(extra="forbid")
    command: str = Field(min_length=1, description="Shell command string to execute")


class DesktopContextArgs(BaseModel):
    """Arguments schema for `desktop_context` (Tier 0 read-only desktop inspection)."""

    model_config = ConfigDict(extra="forbid")
    include_windows: bool = True
    include_workspaces: bool = True
    include_capabilities: bool = False


class CaptureScreenArgs(BaseModel):
    """Arguments schema for `capture_screen`."""

    model_config = ConfigDict(extra="forbid")
    mode: Literal["region", "window", "screen"] = "region"
    geometry: str = ""
    window_target: str = ""


class OcrScreenArgs(BaseModel):
    """Arguments schema for `ocr_screen`."""

    model_config = ConfigDict(extra="forbid")
    mode: Literal["region", "window", "screen"] = "region"
    geometry: str = ""
    window_target: str = ""
    language: str = "eng"


class AnalyzeScreenArgs(BaseModel):
    """Arguments schema for `analyze_screen`."""

    model_config = ConfigDict(extra="forbid")
    prompt: str = Field(min_length=1, description="Question or instruction for screen analysis")
    mode: Literal["region", "window", "screen"] = "region"
    geometry: str = ""
    window_target: str = ""
    allow_cloud: bool = False


class DesktopWindowActionArgs(BaseModel):
    """Arguments schema for `desktop_window_action`."""

    model_config = ConfigDict(extra="forbid")
    action: Literal["focus", "workspace", "move", "resize"]
    target: str = ""
    workspace: str = ""
    x: int = 0
    y: int = 0
    width: int = 0
    height: int = 0


class DesktopInputActionArgs(BaseModel):
    """Arguments schema for `desktop_input_action`."""

    model_config = ConfigDict(extra="forbid")
    action: Literal[
        "click",
        "double_click",
        "right_click",
        "move",
        "drag",
        "scroll",
        "type",
        "key",
    ]
    x: int | None = None
    y: int | None = None
    x2: int | None = None
    y2: int | None = None
    text: str = ""
    key: str = ""
    scroll_delta: int = 0
    target_class: str = ""
    target_title: str = ""
    target_address: str = ""
    control_label: str = ""
    allow_risky: bool = False


class ActInAppArgs(BaseModel):
    """Arguments schema for grounded multi-step `act_in_app` automation."""

    model_config = ConfigDict(extra="forbid")
    target_title: str = Field(min_length=1, description="Substring of target app/window title")
    target_class: str = ""
    steps: list[dict[str, Any]] = Field(min_length=1, max_length=12)
    dry_run: bool = False
    allow_risky: bool = False


class DrawOnScreenArgs(BaseModel):
    """Arguments schema for `draw_on_screen` screen choreography annotations."""

    model_config = ConfigDict(extra="forbid")
    action: Literal["draw", "clear"] = "draw"
    title: str = "Screen Annotation"
    keep_marks: bool = False
    marks: list[dict[str, Any]] = Field(default_factory=list)
    beats: list[dict[str, Any]] = Field(default_factory=list)


class SeePhotoArgs(BaseModel):
    """Arguments schema for `see_photo`."""

    model_config = ConfigDict(extra="forbid")
    image_path: str = Field(min_length=1, description="Local path to image or photo file")
    prompt: str = "Describe and inspect this photo"
    allow_cloud: bool = False


class WebSearchArgs(BaseModel):
    """Arguments schema for `web_search`."""

    model_config = ConfigDict(extra="forbid")
    query: str = Field(min_length=1, description="Search query string")
    max_results: int = Field(default=6, ge=1, le=20)
    provider: str = Field(
        default="",
        description="Optional provider override (auto|searxng|duckduckgo|brave)",
    )


class FetchWebpageArgs(BaseModel):
    """Arguments schema for `fetch_webpage`."""

    model_config = ConfigDict(extra="forbid")
    url: str = Field(min_length=1, description="HTTP/HTTPS URL to fetch cleanly")
    max_chars: int = Field(default=12000, ge=500, le=50000)


class ResearchTopicArgs(BaseModel):
    """Arguments schema for `research_topic`."""

    model_config = ConfigDict(extra="forbid")
    topic: str = Field(min_length=1, description="Topic or research question to synthesize")
    max_sources: int = Field(default=4, ge=1, le=10)
    include_local_docs: bool = True
    collection: str = ""


class IndexDocumentsArgs(BaseModel):
    """Arguments schema for `index_documents`."""

    model_config = ConfigDict(extra="forbid")
    path: str = Field(min_length=1, description="File or directory path to index into FTS5")
    collection: str = "default"
    force: bool = False


class SearchDocumentsArgs(BaseModel):
    """Arguments schema for `search_documents`."""

    model_config = ConfigDict(extra="forbid")
    query: str = Field(min_length=1, description="Search keywords or phrase")
    collection: str = ""
    limit: int = Field(default=8, ge=1, le=25)


class DevWorkspaceInfoArgs(BaseModel):
    """Arguments schema for `dev_workspace_info`."""

    model_config = ConfigDict(extra="forbid")
    project_root: str = ""
    max_files: int = Field(default=80, ge=1, le=500)


class DevGitStatusArgs(BaseModel):
    """Arguments schema for `dev_git_status`."""

    model_config = ConfigDict(extra="forbid")
    project_root: str = ""
    max_entries: int = Field(default=200, ge=1, le=500)


class DevGitDiffArgs(BaseModel):
    """Arguments schema for `dev_git_diff`."""

    model_config = ConfigDict(extra="forbid")
    project_root: str = ""
    staged: bool = False
    base_ref: str = ""
    target: str = ""
    paths: list[str] = Field(default_factory=list)
    max_chars: int = Field(default=16000, ge=256, le=64000)


class DevRunTestsArgs(BaseModel):
    """Arguments schema for `dev_run_tests`."""

    model_config = ConfigDict(extra="forbid")
    project_root: str = ""
    kind: Literal["auto", "test", "lint", "build"] = "auto"
    command: str = ""
    timeout_s: float = Field(default=30.0, ge=1.0, le=60.0)


class DevCodeReviewArgs(BaseModel):
    """Arguments schema for `dev_code_review`."""

    model_config = ConfigDict(extra="forbid")
    project_root: str = ""
    staged: bool = False
    base_ref: str = ""
    include_visual: bool = False
    emit_visual: bool = False


class DevGitBranchArgs(BaseModel):
    """Arguments schema for `dev_git_branch`."""

    model_config = ConfigDict(extra="forbid")
    project_root: str = ""
    action: Literal["list", "create", "delete"] = "list"
    branch_name: str = ""
    start_point: str = ""
    checkout: bool = True
    force: bool = False


class DevGitCommitArgs(BaseModel):
    """Arguments schema for `dev_git_commit`."""

    model_config = ConfigDict(extra="forbid")
    project_root: str = ""
    message: str = Field(min_length=1, description="Commit message")
    stage_paths: list[str] = Field(default_factory=list)
    stage_all: bool = False
    force: bool = False
    amend: bool = False
