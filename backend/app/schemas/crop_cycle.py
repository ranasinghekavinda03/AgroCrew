import re
from datetime import date, datetime
from typing import Literal

from pydantic import BaseModel, ConfigDict, Field, StrictInt, field_validator, model_validator


CropStatus = Literal["planned", "active", "harvested", "cancelled"]
NOTES_MAX_LENGTH = 10_000
ASCII_CALENDAR_DATE_PATTERN = re.compile(r"[0-9]{4}-[0-9]{2}-[0-9]{2}")


class CropCycleFields(BaseModel):
    model_config = ConfigDict(extra="forbid", allow_inf_nan=False)

    crop_type: str = Field(min_length=1, max_length=128)
    variety: str | None = Field(default=None, max_length=128)
    planting_date: date
    expected_harvest_date: date | None = None
    status: CropStatus
    plant_count: StrictInt | None = Field(default=None, gt=0)
    notes: str | None = Field(default=None, max_length=NOTES_MAX_LENGTH)

    @field_validator("planting_date", "expected_harvest_date", mode="before")
    @classmethod
    def accept_iso_calendar_dates_only(cls, value):
        # Pydantic and date.fromisoformat otherwise accept alternate ISO forms.
        if value is None:
            return None
        if isinstance(value, date) and not isinstance(value, datetime):
            return value
        if (
            not isinstance(value, str)
            or ASCII_CALENDAR_DATE_PATTERN.fullmatch(value) is None
        ):
            raise ValueError("Date must use the YYYY-MM-DD format.")
        try:
            return date.fromisoformat(value)
        except ValueError:
            raise ValueError("Date must use the YYYY-MM-DD format.") from None

    @field_validator("crop_type")
    @classmethod
    def normalize_crop_type(cls, value: str) -> str:
        value = value.strip()
        if not value:
            raise ValueError("Crop type must not be empty.")
        return value

    @field_validator("variety")
    @classmethod
    def normalize_variety(cls, value: str | None) -> str | None:
        if value is None:
            return None
        value = value.strip()
        return value or None

    @model_validator(mode="after")
    def harvest_after_planting(self):
        if self.expected_harvest_date and self.expected_harvest_date < self.planting_date:
            raise ValueError("Expected harvest date must not precede planting date.")
        return self


class CropCycleCreate(CropCycleFields):
    farm_id: StrictInt = Field(gt=0)
    status: CropStatus = "planned"


class CropCycleUpdate(CropCycleFields):
    """Full replacement; omitted optional fields are cleared to null."""


class CropCycleArchiveRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    expected_version: StrictInt = Field(gt=0)


class CropCycleResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: int
    farm_id: int
    crop_type: str
    variety: str | None
    planting_date: date
    expected_harvest_date: date | None
    status: CropStatus
    plant_count: int | None
    notes: str | None
    archived_at: datetime | None
    version: int
    created_at: datetime
    updated_at: datetime
