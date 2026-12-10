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
