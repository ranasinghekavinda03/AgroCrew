# AgroCrew Step 30A - Strict CropCycle Date Contract Review Evidence

Evidence date: 2026-12-10

Scope: `BUG-29F-01` request validation, isolated regression tests, and compatibility evidence.

No secrets, tokens, database credentials, user records, or real application data are included.

## 1. Initial Git State

All baseline commands returned exit 0. Actual HEAD was `cd94ece301cd5549beb81ce7fcb2a1ff00c2a7b7` on `main`. `git diff --check` reported only three pre-existing LF-to-CRLF warnings.

```text
 D AgroCrew-Step-28A-Crop-Monitoring-Design-Review-Evidence.md
 D AgroCrew-Step-28D-Observation-UI-Review-Evidence.md
 D AgroCrew-Step-29B1-Observation-Correction-Backend-Review-Evidence.md
 D AgroCrew-Step-29B2-CropCycle-Archive-Backend-Review-Evidence.md
 M README.md
 M docs/AGROCREW_PROJECT_HANDOVER.md
 M docs/phase6-step29b1-observation-correction-backend.md
?? AgroCrew-Step-29C1-Flutter-Correction-Data-Layer-Review-Evidence.md
?? AgroCrew-Step-29C2-Flutter-Archive-Data-Layer-Review-Evidence.md
?? AgroCrew-Step-29D1-1-Correction-UI-Safety-Hardening-Review-Evidence.md
?? AgroCrew-Step-29D1-Flutter-Observation-Correction-UI-Review-Evidence.md
?? AgroCrew-Step-29D2-1-Archive-UI-Result-and-Race-Hardening-Review-Evidence.md
?? AgroCrew-Step-29D2-Flutter-CropCycle-Archive-UI-Review-Evidence.md
?? AgroCrew-Step-29E-1-Full-UI-Navigation-Integration-Review-Evidence.md
?? AgroCrew-Step-29E-Cross-Feature-Integration-Review-Evidence.md
?? AgroCrew-Step-29F-Final-Technical-Audit-Review-Evidence.md
?? docs/phase6-step29a-observation-lifecycle-retention-design.md
?? docs/phase6-step29f-final-technical-audit.md
```

No staged files existed. Every listed pre-existing item was preserved.

## 2. Confirmed Original Validator Behavior

The original `CropCycleFields.accept_iso_calendar_dates_only` accepted non-datetime Python `date` objects, then allowed any string of length 10 to reach `date.fromisoformat`. This admitted ISO week dates because `2026-W50-4` is ten characters and Python normalizes it to `2026-12-10`.

`CropCycleCreate` and `CropCycleUpdate` inherit that validator. `CropCycleResponse` is separate and validates ORM attributes directly.

## 3. Before-Fix Reproduction

The complete focused test module below was created before production source changed. Command:

```powershell
.\.venv\Scripts\python.exe -m pytest -q -rs tests\test_crop_cycle_date_contract.py
```

Actual result: exit 1, `8 failed, 88 passed, 1 warning in 1.57s`.

Observed failures:

- Create and Update schemas accepted `2026-W50-4` in `planting_date`.
- Create and Update schemas accepted `2026-W50-4` in `expected_harvest_date`.
- Authenticated POST returned 201 for each field instead of 422.
- Authenticated PUT returned 200 for each field instead of 422.

This proved the public API silently normalized a representation outside the approved contract.

## 4. Exact Root Cause

String length is not a format grammar. `date.fromisoformat` supports more ISO 8601 forms than the API contract. The validator needed a strict representation boundary before calendar parsing.

## 5. Chosen Validation Approach

One compiled `re.Pattern` uses ASCII `[0-9]` components and `fullmatch`. Matching occurs before `date.fromisoformat`, which remains responsible for Gregorian validity. No whitespace normalization is performed. The existing error message is retained.

## 6. Pydantic and ORM Compatibility

The shared request validator still accepts genuine Python `date` objects and rejects Python `datetime`. Required/optional semantics remain Pydantic-owned. `CropCycleResponse` is unchanged; a focused test proves ORM-style `date` attributes still produce JSON `YYYY-MM-DD` strings.

## 7. Create and PUT API Impact

Invalid week dates now return sanitized HTTP 422 before the service runs. Valid POST remains 201 and valid PUT remains 200. Farm/CropCycle identity, full replacement, response fields, version increments, and ownership behavior are unchanged.

## 8. Valid and Invalid Test Matrix

Valid coverage includes `2026-12-10`, `2024-02-29`, `2027-01-01`, optional null harvest, and internal `date` objects.

Invalid coverage includes week, compact, ordinal, unpadded, datetime/timezone-suffixed, leading/trailing whitespace, fullwidth and mixed Unicode digits, non-leap February 29, impossible day/month, empty string, null planting date, numbers, booleans, floats, lists, dictionaries, and Python `datetime`.

Both date fields and both request classes are covered.

## 9. Version, Rollback, and No-Mutation Assertions

- Invalid POST: zero CropCycle rows.
- Invalid PUT: authoritative JSON remains byte-for-value equivalent, original crop type remains, `version == 1`, and `archived_at is None`.
- Archived valid PUT: 409 and `version == 2` remains unchanged.
- Validation errors omit raw `input`.

## 10. Complete Modified Production Python Source

<!-- SOURCE-BEGIN: backend/app/schemas/crop_cycle.py -->
```python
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
```
<!-- SOURCE-END: backend/app/schemas/crop_cycle.py -->

## 11. Complete New Test Python Source

<!-- SOURCE-BEGIN: backend/tests/test_crop_cycle_date_contract.py -->
```python
from datetime import date, datetime, timezone
from types import SimpleNamespace

import pytest
from fastapi.testclient import TestClient
from pydantic import ValidationError
from sqlalchemy import func, select
from sqlalchemy.orm import Session, sessionmaker

from app.db.models import CropCycle
from app.schemas.crop_cycle import (
    CropCycleCreate,
    CropCycleResponse,
    CropCycleUpdate,
)


PASSWORD = "StrongTestPassword123!"
INVALID_DATE_STRINGS = [
    "2026-W50-4",
    "2026W504",
    "2026-344",
    "20261210",
    "2026-12-1",
    "2026-2-10",
    "2026-12-10T00:00:00",
    "2026-12-10Z",
    "2026-12-10+00:00",
    "2026-12-10 ",
    " 2026-12-10",
    "２０２６-12-10",
    "2026-１２-10",
    "2025-02-29",
    "2026-02-30",
    "2026-13-10",
    "",
]
INVALID_DATE_TYPES = [None, 20261210, 2026.1210, True, False, [], {}]


def _create_values(**overrides: object) -> dict[str, object]:
    values: dict[str, object] = {
        "farm_id": 1,
        "crop_type": "Rice",
        "planting_date": "2026-12-10",
        "expected_harvest_date": "2027-01-01",
        "status": "active",
    }
    values.update(overrides)
    return values


def _update_values(**overrides: object) -> dict[str, object]:
    values = _create_values(**overrides)
    values.pop("farm_id")
    return values


def _login(client: TestClient, email: str) -> str:
    assert client.post(
        "/api/v1/auth/register",
        json={"name": "Date Contract Farmer", "email": email, "password": PASSWORD},
    ).status_code == 201
    response = client.post(
        "/api/v1/auth/login",
        json={"email": email, "password": PASSWORD},
    )
    assert response.status_code == 200
    return response.json()["access_token"]


def _headers(token: str) -> dict[str, str]:
    return {"Authorization": f"Bearer {token}"}


def _farm(client: TestClient, token: str, name: str = "Date Contract Farm") -> int:
    response = client.post(
        "/api/v1/farms",
        headers=_headers(token),
        json={"name": name},
    )
    assert response.status_code == 201
    return response.json()["id"]


def _create_crop(client: TestClient, token: str, farm_id: int) -> dict:
    response = client.post(
        "/api/v1/crops",
        headers=_headers(token),
        json={
            "farm_id": farm_id,
            "crop_type": "Rice",
            "planting_date": "2026-12-10",
            "expected_harvest_date": "2027-01-01",
            "status": "active",
        },
    )
    assert response.status_code == 201
    return response.json()


@pytest.mark.parametrize("schema_type", [CropCycleCreate, CropCycleUpdate])
@pytest.mark.parametrize("field", ["planting_date", "expected_harvest_date"])
@pytest.mark.parametrize("invalid_date", INVALID_DATE_STRINGS)
def test_request_schemas_reject_non_calendar_date_strings(
    schema_type: type[CropCycleCreate] | type[CropCycleUpdate],
    field: str,
    invalid_date: str,
) -> None:
    values = _create_values() if schema_type is CropCycleCreate else _update_values()
    values[field] = invalid_date
    with pytest.raises(ValidationError):
        schema_type.model_validate(values)


@pytest.mark.parametrize("schema_type", [CropCycleCreate, CropCycleUpdate])
@pytest.mark.parametrize("invalid_date", INVALID_DATE_TYPES)
def test_required_planting_date_rejects_null_and_incompatible_types(
    schema_type: type[CropCycleCreate] | type[CropCycleUpdate],
    invalid_date: object,
) -> None:
    values = _create_values() if schema_type is CropCycleCreate else _update_values()
    values["planting_date"] = invalid_date
    with pytest.raises(ValidationError):
        schema_type.model_validate(values)


@pytest.mark.parametrize("schema_type", [CropCycleCreate, CropCycleUpdate])
def test_optional_expected_harvest_date_preserves_null_behavior(
    schema_type: type[CropCycleCreate] | type[CropCycleUpdate],
) -> None:
    values = _create_values() if schema_type is CropCycleCreate else _update_values()
    values["expected_harvest_date"] = None
    assert schema_type.model_validate(values).expected_harvest_date is None


@pytest.mark.parametrize("schema_type", [CropCycleCreate, CropCycleUpdate])
def test_request_schemas_accept_calendar_leap_future_and_internal_dates(
    schema_type: type[CropCycleCreate] | type[CropCycleUpdate],
) -> None:
    string_values = (
        _create_values(
            planting_date="2024-02-29",
            expected_harvest_date="2027-01-01",
        )
        if schema_type is CropCycleCreate
        else _update_values(
            planting_date="2024-02-29",
            expected_harvest_date="2027-01-01",
        )
    )
    parsed = schema_type.model_validate(string_values)
    assert parsed.planting_date == date(2024, 2, 29)
    assert parsed.expected_harvest_date == date(2027, 1, 1)

    internal_values = (
        _create_values(
            planting_date=date(2026, 12, 10),
            expected_harvest_date=date(2027, 1, 1),
        )
        if schema_type is CropCycleCreate
        else _update_values(
            planting_date=date(2026, 12, 10),
            expected_harvest_date=date(2027, 1, 1),
        )
    )
    internal = schema_type.model_validate(internal_values)
    assert internal.planting_date == date(2026, 12, 10)
    assert internal.expected_harvest_date == date(2027, 1, 1)


@pytest.mark.parametrize("schema_type", [CropCycleCreate, CropCycleUpdate])
def test_request_schemas_reject_python_datetime_values(
    schema_type: type[CropCycleCreate] | type[CropCycleUpdate],
) -> None:
    values = _create_values() if schema_type is CropCycleCreate else _update_values()
    values["planting_date"] = datetime(2026, 12, 10, tzinfo=timezone.utc)
    with pytest.raises(ValidationError):
        schema_type.model_validate(values)


def test_response_schema_accepts_orm_style_dates_and_serializes_date_only() -> None:
    now = datetime(2026, 12, 10, 12, tzinfo=timezone.utc)
    response = CropCycleResponse.model_validate(
        SimpleNamespace(
            id=10,
            farm_id=2,
            crop_type="Rice",
            variety=None,
            planting_date=date(2026, 12, 10),
            expected_harvest_date=date(2027, 1, 1),
            status="active",
            plant_count=None,
            notes=None,
            archived_at=None,
            version=3,
            created_at=now,
            updated_at=now,
        )
    )
    assert response.model_dump(mode="json")["planting_date"] == "2026-12-10"
    assert response.model_dump(mode="json")["expected_harvest_date"] == "2027-01-01"


@pytest.mark.parametrize(
    ("field", "invalid_date"),
    [
        ("planting_date", "2026-W50-4"),
        ("expected_harvest_date", "2026-W50-4"),
    ],
)
def test_post_rejects_week_dates_without_inserting_crop_cycle(
    client: TestClient,
    test_session_factory: sessionmaker[Session],
    field: str,
    invalid_date: str,
) -> None:
    token = _login(client, f"post-{field}@example.com")
    farm_id = _farm(client, token)
    payload = _create_values(farm_id=farm_id)
    payload[field] = invalid_date

    response = client.post("/api/v1/crops", headers=_headers(token), json=payload)

    assert response.status_code == 422
    assert "input" not in str(response.json())
    with test_session_factory() as db:
        assert db.scalar(select(func.count()).select_from(CropCycle)) == 0


@pytest.mark.parametrize(
    ("field", "invalid_date"),
    [
        ("planting_date", "2026-W50-4"),
        ("expected_harvest_date", "2026-W50-4"),
    ],
)
def test_put_rejects_week_dates_without_mutating_or_incrementing_version(
    client: TestClient,
    test_session_factory: sessionmaker[Session],
    field: str,
    invalid_date: str,
) -> None:
    token = _login(client, f"put-{field}@example.com")
    crop = _create_crop(client, token, _farm(client, token))
    payload = _update_values(crop_type="Changed")
    payload[field] = invalid_date

    response = client.put(
        f"/api/v1/crops/{crop['id']}",
        headers=_headers(token),
        json=payload,
    )

    assert response.status_code == 422
    assert "input" not in str(response.json())
    detail = client.get(f"/api/v1/crops/{crop['id']}", headers=_headers(token))
    assert detail.status_code == 200
    assert detail.json() == crop
    with test_session_factory() as db:
        persisted = db.get(CropCycle, crop["id"])
        assert persisted is not None
        assert persisted.crop_type == "Rice"
        assert persisted.version == crop["version"] == 1
        assert persisted.archived_at is None


def test_valid_calendar_create_put_and_get_preserve_date_only_contract(
    client: TestClient,
) -> None:
    token = _login(client, "valid-date-contract@example.com")
    crop = _create_crop(client, token, _farm(client, token))
    assert crop["planting_date"] == "2026-12-10"
    assert crop["expected_harvest_date"] == "2027-01-01"

    updated_response = client.put(
        f"/api/v1/crops/{crop['id']}",
        headers=_headers(token),
        json=_update_values(
            planting_date="2024-02-29",
            expected_harvest_date="2027-01-01",
        ),
    )
    assert updated_response.status_code == 200
    assert updated_response.json()["planting_date"] == "2024-02-29"
    assert updated_response.json()["expected_harvest_date"] == "2027-01-01"
    assert updated_response.json()["version"] == 2

    detail = client.get(f"/api/v1/crops/{crop['id']}", headers=_headers(token))
    assert detail.status_code == 200
    assert detail.json() == updated_response.json()


def test_archived_put_with_valid_dates_remains_read_only_and_version_stable(
    client: TestClient,
) -> None:
    token = _login(client, "archived-valid-date@example.com")
    crop = _create_crop(client, token, _farm(client, token))
    archived_response = client.put(
        f"/api/v1/crops/{crop['id']}/archive",
        headers=_headers(token),
        json={"expected_version": 1},
    )
    assert archived_response.status_code == 200
    archived = archived_response.json()

    update = client.put(
        f"/api/v1/crops/{crop['id']}",
        headers=_headers(token),
        json=_update_values(crop_type="Must not change"),
    )
    assert update.status_code == 409
    detail = client.get(f"/api/v1/crops/{crop['id']}", headers=_headers(token))
    assert detail.status_code == 200
    assert detail.json() == archived
    assert detail.json()["version"] == 2


def test_valid_put_preserves_foreign_and_missing_404_equivalence(
    client: TestClient,
) -> None:
    owner = _login(client, "date-owner@example.com")
    other = _login(client, "date-other@example.com")
    crop = _create_crop(client, owner, _farm(client, owner))
    body = _update_values()

    foreign = client.put(
        f"/api/v1/crops/{crop['id']}",
        headers=_headers(other),
        json=body,
    )
    missing = client.put(
        "/api/v1/crops/999999",
        headers=_headers(owner),
        json=body,
    )
    assert foreign.status_code == missing.status_code == 404
    assert foreign.json() == missing.json() == {"detail": "Crop not found."}
```
<!-- SOURCE-END: backend/tests/test_crop_cycle_date_contract.py -->

## 12. Focused Test Results

After the fix:

```text
96 passed, 1 warning in 1.25s; exit 0
```

The warning is the existing Starlette TestClient/httpx deprecation.

## 13. Relevant Backend Regression Results

Command:

```powershell
.\.venv\Scripts\python.exe -m pytest -q -rs -k "crop_cycle or crop_observation"
```

Actual result: `336 passed, 7 skipped, 156 deselected, 1 warning in 17.50s`; exit 0. All skips require explicitly enabled disposable PostgreSQL infrastructure.

## 14. Full Backend Regression Results

Command:

```powershell
.\.venv\Scripts\python.exe -m pytest -q -rs
```

Actual result: `490 passed, 9 skipped, 1 warning in 29.93s`; exit 0. The new total is the historical 394 passes plus 96 focused Step 30A tests.

## 15. Compilation, Alembic, and Flutter Results

| Command | Exit | Result |
|---|---:|---|
| `.\.venv\Scripts\python.exe -m compileall -q app tests` | 0 | No output/errors |
| `.\.venv\Scripts\python.exe -m alembic heads` | 0 | `4c8e29b2a731 (head)` |
| Flutter CropCycle model/service/archive smoke | 0 | 194 passed |

No Flutter production file changed.

## 16. PostgreSQL and Database Safety

No migration is required. PostgreSQL and Docker were not started or contacted. No live migration ran, no Farm/CropCycle/Observation/Correction record was created or modified outside isolated in-memory tests, and no stored dates were rewritten.

## 17. Remaining Limitations

Disposable PostgreSQL runtime, Android runtime, fresh Chrome completion, and manual acceptance remain unverified as recorded in Step 29F. They were deliberately outside Step 30A.

## 18. Source Comparison Method and Result

Each block between machine-readable SOURCE markers is extracted, its CRLF/CR newlines are normalized to LF, and it is compared exactly with the corresponding working-tree file under the same normalization. Final counts are recorded after document generation.

Comparison command exited 0. Two source blocks were compared and both matched exactly:

| Path | Match | Embedded/actual lines | Embedded/actual characters |
|---|---:|---:|---:|
| `backend/app/schemas/crop_cycle.py` | true | 95 / 95 | 3,025 / 3,025 |
| `backend/tests/test_crop_cycle_date_contract.py` | true | 338 / 338 | 11,108 / 11,108 |

Matching count: **2 of 2**. Mismatches: **0**.

## 19. Final Git State

Final HEAD remains `cd94ece301cd5549beb81ce7fcb2a1ff00c2a7b7` on `main`. There are no staged changes. `git diff --check` exits 0 with four LF-to-CRLF warnings and no whitespace error.

```text
 D AgroCrew-Step-28A-Crop-Monitoring-Design-Review-Evidence.md
 D AgroCrew-Step-28D-Observation-UI-Review-Evidence.md
 D AgroCrew-Step-29B1-Observation-Correction-Backend-Review-Evidence.md
 D AgroCrew-Step-29B2-CropCycle-Archive-Backend-Review-Evidence.md
 M README.md
 M backend/app/schemas/crop_cycle.py
 M docs/AGROCREW_PROJECT_HANDOVER.md
 M docs/phase6-step29b1-observation-correction-backend.md
?? AgroCrew-Step-29C1-Flutter-Correction-Data-Layer-Review-Evidence.md
?? AgroCrew-Step-29C2-Flutter-Archive-Data-Layer-Review-Evidence.md
?? AgroCrew-Step-29D1-1-Correction-UI-Safety-Hardening-Review-Evidence.md
?? AgroCrew-Step-29D1-Flutter-Observation-Correction-UI-Review-Evidence.md
?? AgroCrew-Step-29D2-1-Archive-UI-Result-and-Race-Hardening-Review-Evidence.md
?? AgroCrew-Step-29D2-Flutter-CropCycle-Archive-UI-Review-Evidence.md
?? AgroCrew-Step-29E-1-Full-UI-Navigation-Integration-Review-Evidence.md
?? AgroCrew-Step-29E-Cross-Feature-Integration-Review-Evidence.md
?? AgroCrew-Step-29F-Final-Technical-Audit-Review-Evidence.md
?? AgroCrew-Step-30A-Strict-CropCycle-Date-Contract-Review-Evidence.md
?? backend/tests/test_crop_cycle_date_contract.py
?? docs/phase6-step29a-observation-lifecycle-retention-design.md
?? docs/phase6-step29f-final-technical-audit.md
?? docs/phase7-step30a-strict-crop-cycle-date-contract.md
```

Step 30A owns only the schema modification and the three new Step 30A files. All other entries pre-date this step. No file was staged, committed, pushed, restored, reset, rebased, or deleted.

## 20. Verdict

**PASS.** The defect was reproduced before the fix, the production change is minimal, focused and full regression suites pass, compatibility is preserved, and no database/infrastructure/Git-history operation occurred.

No manual project actions are required. User-directed manual testing remains postponed.
