"""Formalized declarative SKILL.md lifecycle: parsing, validation, install & loading."""

from .installer import (
    SkillInstallResult,
    default_skills_dir,
    install_skill,
    remove_skill,
    set_skill_enabled,
)
from .loader import BUILTIN_SKILLS_HEADER_ONLY, SkillHeader, SkillLoader
from .validation import (
    FORBIDDEN_ESCALATION_KEYS,
    FORBIDDEN_TOOL_TOKENS,
    SkillConflict,
    SkillManifest,
    SkillValidationResult,
    detect_skill_conflicts,
    parse_yaml_frontmatter,
    validate_skill_file,
    validate_skill_markdown,
)

__all__ = [
    "BUILTIN_SKILLS_HEADER_ONLY",
    "FORBIDDEN_ESCALATION_KEYS",
    "FORBIDDEN_TOOL_TOKENS",
    "SkillConflict",
    "SkillHeader",
    "SkillInstallResult",
    "SkillLoader",
    "SkillManifest",
    "SkillValidationResult",
    "default_skills_dir",
    "detect_skill_conflicts",
    "install_skill",
    "parse_yaml_frontmatter",
    "remove_skill",
    "set_skill_enabled",
    "validate_skill_file",
    "validate_skill_markdown",
]
