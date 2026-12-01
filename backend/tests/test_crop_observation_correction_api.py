from datetime import datetime, timezone
from uuid import UUID, uuid4

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import func, select
from sqlalchemy.orm import Session, sessionmaker

from app.db.models import CropObservation, CropObservationCorrection
from app.services.crop_observation_correction_service import (
    CropObservationCorrectionServiceError,
)


PASSWORD = "StrongTestPassword123!"


def _login(client: TestClient, email: str) -> str:
    assert client.post(
        "/api/v1/auth/register",
        json={"name": "Correction Farmer", "email": email, "password": PASSWORD},
    ).status_code == 201
    response = client.post(
        "/api/v1/auth/login", json={"email": email, "password": PASSWORD}
    )
    assert response.status_code == 200
    return response.json()["access_token"]


def _headers(token: str, key: UUID | str | None = None) -> dict[str, str]:
    headers = {"Authorization": f"Bearer {token}"}
    if key is not None:
        headers["Idempotency-Key"] = str(key)
    return headers


def _graph(client: TestClient, token: str, suffix: str = "") -> tuple[dict, dict]:
    farm = client.post(
        "/api/v1/farms",
        headers=_headers(token),
        json={"name": f"Correction Farm {suffix}"},
    ).json()
    crop = client.post(
        "/api/v1/crops",
        headers=_headers(token),
        json={
            "farm_id": farm["id"],
            "crop_type": "Tomato",
            "planting_date": "2026-11-01",
        },
    ).json()
    observation = client.post(
        f"/api/v1/crops/{crop['id']}/observations",
        headers=_headers(token),
        json={
            "observation_date": "2026-11-20",
            "category": "general",
            "notes": "Original farmer note",
        },
    ).json()
    return crop, observation


def _payload(predecessor: int | None = None, **overrides) -> dict:
    return {
        "supersedes_correction_id": predecessor,
        "observation_date": "2026-11-30",
        "category": "growth",
        "notes": "  Corrected farmer observation.  ",
        "reason": "  I selected the wrong date.  ",
        **overrides,
    }


def _url(crop: dict, observation: dict) -> str:
    return (
        f"/api/v1/crops/{crop['id']}/observations/"
        f"{observation['id']}/corrections"
    )


def test_create_chain_history_idempotency_and_backward_compatibility(
    client: TestClient,
    test_session_factory: sessionmaker[Session],
) -> None:
    token = _login(client, "correction-contract@example.com")
    crop, original = _graph(client, token)
    base_url = _url(crop, original)
    first_key = uuid4()
    first = client.post(
        base_url,
        headers=_headers(token, first_key),
        json=_payload(),
    )
    assert first.status_code == 201
    first_body = first.json()
    assert set(first_body) == {
        "id", "observation_id", "supersedes_correction_id", "observation_date",
        "category", "notes", "reason", "created_at",
    }
    assert "idempotency_key" not in first.text
    assert first_body["observation_id"] == original["id"]
    assert first_body["supersedes_correction_id"] is None
    assert first_body["notes"] == "Corrected farmer observation."
    assert first_body["reason"] == "I selected the wrong date."

    replay = client.post(
        base_url,
        headers=_headers(token, first_key),
        json=_payload(),
    )
    assert replay.status_code == 201
    assert replay.json() == first_body

    second = client.post(
        base_url,
        headers=_headers(token, uuid4()),
        json=_payload(
            first_body["id"],
            observation_date="2026-12-01",
            category="soil",
            notes="Second corrected snapshot",
            reason="The category also needed correction",
        ),
    )
    assert second.status_code == 201

    history = client.get(base_url, headers=_headers(token))
    assert history.status_code == 200
    body = history.json()
    assert body["original"] == original
    assert [item["id"] for item in body["corrections"]] == [
        first_body["id"], second.json()["id"]
    ]
    assert body["latest"] == {
        "source": "correction",
        "observation_id": original["id"],
        "correction_id": second.json()["id"],
        "crop_cycle_id": crop["id"],
        "observation_date": "2026-12-01",
        "category": "soil",
        "notes": "Second corrected snapshot",
        "created_at": second.json()["created_at"],
    }
    assert "idempotency" not in history.text

    # Step 29B1 intentionally leaves existing Flutter-compatible reads original.
    detail = client.get(
        f"/api/v1/crops/{crop['id']}/observations/{original['id']}",
        headers=_headers(token),
    )
    timeline = client.get(
        f"/api/v1/crops/{crop['id']}/observations", headers=_headers(token)
    )
    assert detail.json() == original
    assert timeline.json() == [original]
    with test_session_factory() as db:
        assert db.scalar(select(func.count()).select_from(CropObservation)) == 1
        assert db.scalar(
            select(func.count()).select_from(CropObservationCorrection)
        ) == 2
        assert db.get(CropObservation, original["id"]).notes == "Original farmer note"


def test_empty_and_paginated_history_always_returns_independent_latest(
    client: TestClient,
    test_session_factory: sessionmaker[Session],
) -> None:
    token = _login(client, "correction-history@example.com")
    crop, original = _graph(client, token)
    url = _url(crop, original)
    empty = client.get(url, headers=_headers(token)).json()
    assert empty["corrections"] == []
    assert empty["latest"]["source"] == "original"
    assert empty["latest"]["correction_id"] is None
    predecessor = None
    created = []
    for index in range(3):
        response = client.post(
            url,
            headers=_headers(token, uuid4()),
            json=_payload(
                predecessor,
                notes=f"Correction {index}",
                reason=f"Reason {index}",
            ),
        )
        assert response.status_code == 201
        created.append(response.json())
        predecessor = response.json()["id"]
    with test_session_factory() as db:
        reversed_stamps = [
            datetime(2026, 12, 3, tzinfo=timezone.utc),
            datetime(2026, 12, 2, tzinfo=timezone.utc),
            datetime(2026, 12, 1, tzinfo=timezone.utc),
        ]
        for correction, stamp in zip(created, reversed_stamps, strict=True):
            persisted = db.get(CropObservationCorrection, correction["id"])
            assert persisted is not None
            persisted.created_at = stamp
        db.commit()
    page = client.get(f"{url}?limit=1&offset=1", headers=_headers(token)).json()
    assert [item["id"] for item in page["corrections"]] == [created[1]["id"]]
    assert page["latest"]["correction_id"] == created[2]["id"]
    assert page["limit"] == 1 and page["offset"] == 1


def test_stale_and_invalid_predecessors_are_distinguished(client: TestClient) -> None:
    token = _login(client, "correction-predecessor@example.com")
    crop, observation = _graph(client, token)
    _, other_observation = _graph(client, token, "Other")
    url = _url(crop, observation)
    first = client.post(
        url, headers=_headers(token, uuid4()), json=_payload()
    ).json()
    second = client.post(
        url,
        headers=_headers(token, uuid4()),
        json=_payload(first["id"], notes="Second", reason="Second reason"),
    )
    assert second.status_code == 201
    for predecessor in (None, first["id"]):
        stale = client.post(
            url,
            headers=_headers(token, uuid4()),
            json=_payload(predecessor, notes="Stale", reason="Stale reason"),
        )
        assert stale.status_code == 409
        assert stale.json() == {
            "detail": "Correction conflicts with the current history state."
        }
    missing = client.post(
        url,
        headers=_headers(token, uuid4()),
        json=_payload(999_999),
    )
    assert missing.status_code == 404
    assert missing.json() == {"detail": "Correction predecessor not found."}

    other_url = (
        f"/api/v1/crops/{other_observation['crop_cycle_id']}/observations/"
        f"{other_observation['id']}/corrections"
    )
    wrong_base = client.post(
        other_url,
        headers=_headers(token, uuid4()),
        json=_payload(first["id"]),
    )
    assert wrong_base.status_code == 404


def test_owner_isolation_and_cross_account_key_safety(client: TestClient) -> None:
    owner = _login(client, "correction-owner@example.com")
    other = _login(client, "correction-other@example.com")
    crop, observation = _graph(client, owner, "Owner")
    other_crop, other_observation = _graph(client, other, "Other")
    key = uuid4()
    assert client.post(
        _url(crop, observation), headers=_headers(owner, key), json=_payload()
    ).status_code == 201

    foreign_url = _url(crop, observation)
    missing_url = "/api/v1/crops/999999/observations/999999/corrections"
    for method in ("get", "post"):
        kwargs = {"headers": _headers(other, uuid4())}
        if method == "post":
            kwargs["json"] = _payload()
        foreign = getattr(client, method)(foreign_url, **kwargs)
        missing = getattr(client, method)(missing_url, **kwargs)
        assert foreign.status_code == missing.status_code == 404
        assert foreign.json() == missing.json() == {"detail": "Observation not found."}

    reused = client.post(
        _url(other_crop, other_observation),
        headers=_headers(other, key),
        json=_payload(),
    )
    assert reused.status_code == 409
    assert reused.json() == {
        "detail": "Correction conflicts with the current history state."
    }
    assert str(observation["id"]) not in reused.text
    assert "Original farmer note" not in reused.text


def test_same_key_different_request_or_base_conflicts_without_new_row(
    client: TestClient, test_session_factory: sessionmaker[Session]
) -> None:
    token = _login(client, "correction-key-conflict@example.com")
    crop, observation = _graph(client, token, "First")
    other_crop, other_observation = _graph(client, token, "Second")
    key = uuid4()
    assert client.post(
        _url(crop, observation), headers=_headers(token, key), json=_payload()
    ).status_code == 201
    changed = client.post(
        _url(crop, observation),
        headers=_headers(token, key),
        json=_payload(notes="Different normalized content"),
    )
    different_base = client.post(
        _url(other_crop, other_observation),
        headers=_headers(token, key),
        json=_payload(),
    )
    assert changed.status_code == different_base.status_code == 409
    with test_session_factory() as db:
        assert db.scalar(
            select(func.count()).select_from(CropObservationCorrection)
        ) == 1


@pytest.mark.parametrize(
    "payload",
    [
        {**_payload(), "supersedes_correction_id": 0},
        {**_payload(), "observation_date": "2026-W48-5"},
        {**_payload(), "observation_date": "２０２６-１１-３０"},
        {**_payload(), "category": "disease"},
        {**_payload(), "notes": "   "},
        {**_payload(), "notes": "x" * 10_001},
        {**_payload(), "reason": "\t"},
        {**_payload(), "reason": "x" * 2_001},
        {**_payload(), "user_id": 1},
    ],
)
def test_invalid_payloads_are_422_and_do_not_insert(
    client: TestClient,
    test_session_factory: sessionmaker[Session],
    payload: dict,
) -> None:
    token = _login(client, f"correction-invalid-{abs(hash(str(payload))) }@example.com")
    crop, observation = _graph(client, token)
    response = client.post(
        _url(crop, observation),
        headers=_headers(token, uuid4()),
        json=payload,
    )
    assert response.status_code == 422
    assert all("input" not in item for item in response.json()["detail"])
    with test_session_factory() as db:
        assert db.scalar(
            select(func.count()).select_from(CropObservationCorrection)
        ) == 0


@pytest.mark.parametrize("key", [None, "not-a-uuid", "00000000-0000-0000-0000-00000000000z"])
def test_missing_or_invalid_idempotency_key_is_422(
    client: TestClient, key: str | None
) -> None:
    token = _login(client, f"correction-header-{key}@example.com")
    crop, observation = _graph(client, token)
    response = client.post(
        _url(crop, observation), headers=_headers(token, key), json=_payload()
    )
    assert response.status_code == 422


@pytest.mark.parametrize(
    "path",
    [
        "/api/v1/crops/0/observations/1/corrections",
        "/api/v1/crops/1/observations/0/corrections",
        "/api/v1/crops/1/observations/1/corrections?limit=0",
        "/api/v1/crops/1/observations/1/corrections?limit=101",
        "/api/v1/crops/1/observations/1/corrections?offset=-1",
    ],
)
def test_path_and_pagination_bounds_are_422(client: TestClient, path: str) -> None:
    token = _login(client, f"correction-bounds-{abs(hash(path))}@example.com")
    assert client.get(path, headers=_headers(token)).status_code == 422


def test_routes_require_authentication(client: TestClient) -> None:
    url = "/api/v1/crops/1/observations/1/corrections"
    assert client.get(url).status_code == 401
    assert client.post(url, headers={"Idempotency-Key": str(uuid4())}, json=_payload()).status_code == 401


def test_route_sanitizes_service_errors(
    client: TestClient, monkeypatch: pytest.MonkeyPatch
) -> None:
    token = _login(client, "correction-error@example.com")
    crop, observation = _graph(client, token)

    def fail(*_args, **_kwargs):
        raise CropObservationCorrectionServiceError("secret SQL")

    monkeypatch.setattr(
        "app.api.v1.endpoints.crop_observation_corrections.create_crop_observation_correction",
        fail,
    )
    response = client.post(
        _url(crop, observation), headers=_headers(token, uuid4()), json=_payload()
    )
    assert response.status_code == 500
    assert response.json() == {
        "detail": "Unable to process the correction operation at this time."
    }
    assert "secret" not in response.text


def test_openapi_documents_secure_additive_contract(client: TestClient) -> None:
    schema = client.get("/openapi.json").json()
    path = schema["paths"][
        "/api/v1/crops/{crop_cycle_id}/observations/{observation_id}/corrections"
    ]
    assert set(path) >= {"post", "get"}
    for operation in (path["post"], path["get"]):
        assert operation["security"] == [{"HTTPBearer": []}]
        assert {"401", "404", "409", "422"}.issubset(operation["responses"])
    headers = [item for item in path["post"]["parameters"] if item["in"] == "header"]
    assert any(item["name"] == "Idempotency-Key" and item["required"] for item in headers)
    response_schema = schema["components"]["schemas"]["CropObservationCorrectionResponse"]
    assert "idempotency_key" not in response_schema["properties"]
