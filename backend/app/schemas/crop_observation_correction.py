import re
from datetime import date, datetime
from typing import Literal

from pydantic import BaseModel, ConfigDict, Field, StrictInt, field_validator

from app.schemas.crop_observation import (
    CropObservationCategory,
    CropObservationResponse,
    NOTES_MAX_LENGTH,
)


REASON_MAX_LENGTH = 2_000


class CropObservationCorrectionCreate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    supersedes_correction_id: StrictInt | None
    observation_date: date
    category: CropObservationCategory
    notes: str = Field(min_length=1, max_length=NOTES_MAX_LENGTH)
    reason: str = Field(min_length=1, max_length=REASON_MAX_LENGTH)

    @field_validator("supersedes_correction_id")
    @classmethod
    def predecessor_must_be_positive(cls, value: int | None) -> int | None:
        if value is not None and value <= 0:
            raise ValueError("Correction predecessor ID must be positive.")
        return value

    @field_validator("observation_date", mode="before")
    @classmethod
    def accept_ascii_calendar_date_only(cls, value):
        if isinstance(value, date) and not isinstance(value, datetime):
            return value
        if not isinstance(value, str) or re.fullmatch(
            r"[0-9]{4}-[0-9]{2}-[0-9]{2}", value
        ) is None:
            raise ValueError("Date must use the YYYY-MM-DD format.")
        try:
            return date.fromisoformat(value)
        except ValueError:
            raise ValueError("Date must use the YYYY-MM-DD format.") from None

    @field_validator("notes", "reason", mode="before")
    @classmethod
    def normalize_required_text(cls, value):
        if isinstance(value, str):
            return value.strip()
        return value


class CropObservationCorrectionResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: int
    observation_id: int
    supersedes_correction_id: int | None
    observation_date: date
    category: CropObservationCategory
    notes: str
    reason: str
    created_at: datetime


class CropObservationLatestResponse(BaseModel):
    source: Literal["original", "correction"]
    observation_id: int
    correction_id: int | None
    crop_cycle_id: int
    observation_date: date
    category: CropObservationCategory
    notes: str
    created_at: datetime


class CropObservationCorrectionHistoryResponse(BaseModel):
    original: CropObservationResponse
    corrections: list[CropObservationCorrectionResponse]
    latest: CropObservationLatestResponse
    limit: int
    offset: int
