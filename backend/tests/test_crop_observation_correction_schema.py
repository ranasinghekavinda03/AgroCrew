from datetime import date

import pytest
from pydantic import ValidationError

from app.schemas.crop_observation_correction import CropObservationCorrectionCreate


VALID = {
    "supersedes_correction_id": None,
    "observation_date": "2026-11-30",
    "category": "growth",
    "notes": "  Corrected farmer observation.  ",
    "reason": "  I selected the wrong date.  ",
}


@pytest.mark.parametrize(
    "category",
    ["general", "growth", "irrigation", "pest_or_disease_symptom", "soil", "other"],
)
def test_correction_schema_accepts_categories_and_normalizes_text(category: str) -> None:
    value = CropObservationCorrectionCreate(**{**VALID, "category": category})
    assert value.category == category
    assert value.notes == "Corrected farmer observation."
    assert value.reason == "I selected the wrong date."
    assert value.supersedes_correction_id is None


def test_correction_schema_accepts_positive_predecessor() -> None:
    value = CropObservationCorrectionCreate(
        **{**VALID, "supersedes_correction_id": 7}
    )
    assert value.supersedes_correction_id == 7


@pytest.mark.parametrize("value", [0, -1, 1.0, "1", True])
def test_correction_schema_rejects_invalid_predecessor(value: object) -> None:
    with pytest.raises(ValidationError):
        CropObservationCorrectionCreate(
            **{**VALID, "supersedes_correction_id": value}
        )


@pytest.mark.parametrize("field,limit", [("notes", 10_000), ("reason", 2_000)])
def test_correction_schema_text_boundaries(field: str, limit: int) -> None:
    accepted = CropObservationCorrectionCreate(
        **{**VALID, field: "🌱" * limit}
    )
    assert len(getattr(accepted, field)) == limit
    with pytest.raises(ValidationError):
        CropObservationCorrectionCreate(
            **{**VALID, field: f"  {'🌱' * (limit + 1)}  "}
        )


@pytest.mark.parametrize("field", ["notes", "reason"])
@pytest.mark.parametrize("value", [None, "", "   ", "\t\r\n"])
def test_correction_schema_rejects_missing_or_blank_text(
    field: str, value: object
) -> None:
    payload = {**VALID}
    if value is None:
        payload.pop(field)
    else:
        payload[field] = value
    with pytest.raises(ValidationError):
        CropObservationCorrectionCreate(**payload)


@pytest.mark.parametrize(
    "raw",
    [
        "2026-W48-5", "20261130", "2026-334", "2026-1-01", "2026-11-3",
        "2026-02-30", "2026-11-30T00:00:00", "２０２６-１１-３０",
        "٢٠٢٦-١١-٣٠", 20261130,
    ],
)
def test_correction_schema_rejects_non_exact_calendar_dates(raw: object) -> None:
    with pytest.raises(ValidationError):
        CropObservationCorrectionCreate(**{**VALID, "observation_date": raw})


@pytest.mark.parametrize(
    "raw,expected",
    [("2024-02-29", date(2024, 2, 29)), ("2099-12-31", date(2099, 12, 31))],
)
def test_correction_schema_accepts_leap_and_future_dates(raw: str, expected: date) -> None:
    assert CropObservationCorrectionCreate(
        **{**VALID, "observation_date": raw}
    ).observation_date == expected


@pytest.mark.parametrize(
    "field",
    ["id", "observation_id", "crop_cycle_id", "user_id", "created_at", "idempotency_key"],
)
def test_correction_schema_forbids_server_fields(field: str) -> None:
    with pytest.raises(ValidationError):
        CropObservationCorrectionCreate(**{**VALID, field: 1})


def test_correction_schema_requires_explicit_predecessor_key() -> None:
    payload = {**VALID}
    payload.pop("supersedes_correction_id")
    with pytest.raises(ValidationError):
        CropObservationCorrectionCreate(**payload)
