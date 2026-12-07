"""Specialist background agents (`Researcher`, `Coder`, `Organizer`) & bounded manager."""

from __future__ import annotations

from .base import (
    AgentStepResult,
    ScopedAgentBroker,
    SpecialistAgent,
    SpecialistProfile,
    TrackedProcessRegistry,
)
from .coder import CODER_PROFILE, CoderAgent
from .manager import SPECIALIST_REGISTRY, BackgroundAgentManager, get_specialist_agent
from .organizer import ORGANIZER_PROFILE, OrganizerAgent
from .researcher import RESEARCHER_PROFILE, ResearcherAgent

__all__ = [
    "AgentStepResult",
    "BackgroundAgentManager",
    "CODER_PROFILE",
    "CoderAgent",
    "ORGANIZER_PROFILE",
    "OrganizerAgent",
    "RESEARCHER_PROFILE",
    "ResearcherAgent",
    "SPECIALIST_REGISTRY",
    "ScopedAgentBroker",
    "SpecialistAgent",
    "SpecialistProfile",
    "TrackedProcessRegistry",
    "get_specialist_agent",
]
