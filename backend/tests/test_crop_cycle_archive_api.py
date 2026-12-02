from uuid import uuid4

from fastapi.testclient import TestClient
from sqlalchemy import func, select
from sqlalchemy.orm import Session, sessionmaker

from app.db.models import CropCycle, CropObservation, CropObservationCorrection


PASSWORD = "StrongTestPassword123!"


def _login(client: TestClient, email: str) -> str:
    assert client.post(
        "/api/v1/auth/register",
        json={"name": "Farmer", "email": email, "password": PASSWORD},
    ).status_code == 201
    response = client.post(
        "/api/v1/auth/login", json={"email": email, "password": PASSWORD}
    )
    assert response.status_code == 200
    return response.json()["access_token"]


def _headers(token: str) -> dict[str, str]:
    return {"Authorization": f"Bearer {token}"}


def _farm(client: TestClient, token: str, name: str = "Farm") -> int:
    response = client.post(
        "/api/v1/farms", headers=_headers(token), json={"name": name}
    )
    assert response.status_code == 201
    return response.json()["id"]


def _crop(
    client: TestClient,
    token: str,
    farm_id: int,
    *,
    crop_type: str = "Tomato",
    status: str = "planned",
) -> dict:
    response = client.post(
        "/api/v1/crops",
        headers=_headers(token),
        json={
            "farm_id": farm_id,
            "crop_type": crop_type,
            "planting_date": "2026-10-15",
            "status": status,
        },
    )
    assert response.status_code == 201
    return response.json()


def _archive(client: TestClient, token: str, crop_id: int, version: int):
    return client.put(
        f"/api/v1/crops/{crop_id}/archive",
        headers=_headers(token),
        json={"expected_version": version},
    )


def test_archive_restore_noops_stale_versions_and_status_preservation(
    client: TestClient,
) -> None:
    token = _login(client, "archive-lifecycle@example.com")
    crop = _crop(client, token, _farm(client, token), status="harvested")

    archived_response = _archive(client, token, crop["id"], 1)
    assert archived_response.status_code == 200
    archived = archived_response.json()
    assert archived["archived_at"] is not None
    assert archived["version"] == 2
    assert archived["status"] == "harvested"

    repeated = _archive(client, token, crop["id"], 2)
    assert repeated.status_code == 200
    assert repeated.json()["archived_at"] == archived["archived_at"]
    assert repeated.json()["version"] == 2
    assert _archive(client, token, crop["id"], 1).status_code == 409

    restored_response = client.request(
        "DELETE",
        f"/api/v1/crops/{crop['id']}/archive",
        headers=_headers(token),
        json={"expected_version": 2},
    )
    assert restored_response.status_code == 200
    restored = restored_response.json()
    assert restored["archived_at"] is None
    assert restored["version"] == 3
    assert restored["status"] == "harvested"

    repeated_restore = client.request(
        "DELETE",
        f"/api/v1/crops/{crop['id']}/archive",
        headers=_headers(token),
        json={"expected_version": 3},
    )
    assert repeated_restore.status_code == 200
    assert repeated_restore.json()["version"] == 3
    stale_restore = client.request(
        "DELETE",
        f"/api/v1/crops/{crop['id']}/archive",
        headers=_headers(token),
        json={"expected_version": 2},
    )
    assert stale_restore.status_code == 409


def test_archive_auth_ownership_not_found_and_validation(client: TestClient) -> None:
    owner = _login(client, "archive-owner@example.com")
    other = _login(client, "archive-other@example.com")
    crop = _crop(client, owner, _farm(client, owner))
    foreign = _archive(client, other, crop["id"], 1)
    missing = _archive(client, owner, 999999, 1)
    assert foreign.status_code == missing.status_code == 404
    assert foreign.json() == missing.json() == {"detail": "Crop not found."}
    assert _archive(client, "invalid", crop["id"], 1).status_code == 401

    for body in (
        {},
        {"expected_version": 0},
        {"expected_version": -1},
        {"expected_version": True},
        {"expected_version": 1.0},
        {"expected_version": "1"},
        {"expected_version": 1, "version": 1},
    ):
        assert client.put(
            f"/api/v1/crops/{crop['id']}/archive",
            headers=_headers(owner),
            json=body,
        ).status_code == 422
    assert client.put(
        "/api/v1/crops/0/archive",
        headers=_headers(owner),
        json={"expected_version": 1},
    ).status_code == 422


def test_archive_partition_filter_farm_pagination_order_and_isolation(
    client: TestClient,
) -> None:
    owner = _login(client, "archive-list-owner@example.com")
    other = _login(client, "archive-list-other@example.com")
    first_farm = _farm(client, owner, "First")
    second_farm = _farm(client, owner, "Second")
    other_farm = _farm(client, other, "Other")
    first = _crop(client, owner, first_farm, crop_type="First")
    second = _crop(client, owner, second_farm, crop_type="Second")
    foreign = _crop(client, other, other_farm, crop_type="Foreign")
    assert _archive(client, owner, first["id"], 1).status_code == 200
    assert _archive(client, other, foreign["id"], 1).status_code == 200

    assert [item["id"] for item in client.get(
        "/api/v1/crops", headers=_headers(owner)
    ).json()] == [second["id"]]
    assert [item["id"] for item in client.get(
        "/api/v1/crops?archived=false", headers=_headers(owner)
    ).json()] == [second["id"]]
    assert [item["id"] for item in client.get(
        "/api/v1/crops?archived=true", headers=_headers(owner)
    ).json()] == [first["id"]]
    assert client.get(
        f"/api/v1/crops?archived=true&farm_id={second_farm}",
        headers=_headers(owner),
    ).json() == []
    assert [item["id"] for item in client.get(
        f"/api/v1/crops?archived=true&farm_id={first_farm}&limit=1&offset=0",
        headers=_headers(owner),
    ).json()] == [first["id"]]
    assert client.get(
        "/api/v1/crops?archived=true&offset=1", headers=_headers(owner)
    ).json() == []
    assert client.get(
        "/api/v1/crops?archived=invalid", headers=_headers(owner)
    ).status_code == 422


def test_archived_crop_blocks_put_and_observation_without_side_effects(
    client: TestClient,
    test_session_factory: sessionmaker[Session],
) -> None:
    token = _login(client, "archive-mutations@example.com")
    crop = _crop(client, token, _farm(client, token), status="active")
    archived = _archive(client, token, crop["id"], 1).json()

    update = client.put(
        f"/api/v1/crops/{crop['id']}",
        headers=_headers(token),
        json={
            "crop_type": "Changed",
            "planting_date": "2026-10-15",
            "status": "cancelled",
        },
    )
    observation = client.post(
        f"/api/v1/crops/{crop['id']}/observations",
        headers=_headers(token),
        json={
            "observation_date": "2026-12-01",
            "category": "general",
            "notes": "Must not persist",
        },
    )
    assert update.status_code == observation.status_code == 409
    detail = client.get(
        f"/api/v1/crops/{crop['id']}", headers=_headers(token)
    )
    assert detail.status_code == 200
    assert detail.json()["crop_type"] == "Tomato"
    assert detail.json()["version"] == archived["version"]
    with test_session_factory() as db:
        assert db.scalar(select(func.count()).select_from(CropObservation)) == 0


def test_archived_correction_rejects_new_but_allows_identical_replay_and_reads(
    client: TestClient,
    test_session_factory: sessionmaker[Session],
) -> None:
    token = _login(client, "archive-correction@example.com")
    crop = _crop(client, token, _farm(client, token))
    observation_response = client.post(
        f"/api/v1/crops/{crop['id']}/observations",
        headers=_headers(token),
        json={
            "observation_date": "2026-12-01",
            "category": "general",
            "notes": "Original",
        },
    )
    assert observation_response.status_code == 201
    observation = observation_response.json()
    replay_key = str(uuid4())
    correction_body = {
        "supersedes_correction_id": None,
        "observation_date": "2026-12-01",
        "category": "growth",
        "notes": "Corrected",
        "reason": "Typo",
    }
    correction_url = (
        f"/api/v1/crops/{crop['id']}/observations/{observation['id']}/corrections"
    )
    created = client.post(
        correction_url,
        headers={**_headers(token), "Idempotency-Key": replay_key},
        json=correction_body,
    )
    assert created.status_code == 201
    assert _archive(client, token, crop["id"], 1).status_code == 200

    replay = client.post(
        correction_url,
        headers={**_headers(token), "Idempotency-Key": replay_key},
        json=correction_body,
    )
    assert replay.status_code == 201
    assert replay.json()["id"] == created.json()["id"]
    new_correction = client.post(
        correction_url,
        headers={**_headers(token), "Idempotency-Key": str(uuid4())},
        json={**correction_body, "supersedes_correction_id": created.json()["id"]},
    )
    assert new_correction.status_code == 409
    changed_replay = client.post(
        correction_url,
        headers={**_headers(token), "Idempotency-Key": replay_key},
        json={**correction_body, "notes": "Different"},
    )
    assert changed_replay.status_code == 409
    assert client.get(
        f"/api/v1/crops/{crop['id']}/observations/{observation['id']}",
        headers=_headers(token),
    ).status_code == 200
    history = client.get(correction_url, headers=_headers(token))
    assert history.status_code == 200
    assert [item["id"] for item in history.json()["corrections"]] == [
        created.json()["id"]
    ]
    with test_session_factory() as db:
        assert db.scalar(
            select(func.count()).select_from(CropObservationCorrection)
        ) == 1


def test_archive_preserves_existing_restrictive_delete_behavior(
    client: TestClient,
) -> None:
    token = _login(client, "archive-delete@example.com")
    farm_id = _farm(client, token)
    childless = _crop(client, token, farm_id, crop_type="Childless")
    assert _archive(client, token, childless["id"], 1).status_code == 200
    assert client.delete(
        f"/api/v1/crops/{childless['id']}", headers=_headers(token)
    ).status_code == 204

    protected = _crop(client, token, farm_id, crop_type="Protected")
    observation = client.post(
        f"/api/v1/crops/{protected['id']}/observations",
        headers=_headers(token),
        json={
            "observation_date": "2026-12-01",
            "category": "general",
            "notes": "History remains protected",
        },
    )
    assert observation.status_code == 201
    assert _archive(client, token, protected["id"], 1).status_code == 200
    assert client.delete(
        f"/api/v1/crops/{protected['id']}", headers=_headers(token)
    ).status_code == 409
    assert client.get(
        f"/api/v1/crops/{protected['id']}", headers=_headers(token)
    ).status_code == 200
    assert client.get(
        f"/api/v1/crops/{protected['id']}/observations/{observation.json()['id']}",
        headers=_headers(token),
    ).status_code == 200


def test_archive_openapi_documents_delete_body_and_security(client: TestClient) -> None:
    schema = client.get("/openapi.json").json()
    path = schema["paths"]["/api/v1/crops/{crop_cycle_id}/archive"]
    for method in ("put", "delete"):
        operation = path[method]
        assert operation["security"] == [{"HTTPBearer": []}]
        assert "requestBody" in operation
        assert {"200", "401", "404", "409", "422"}.issubset(
            operation["responses"]
        )
    request_properties = schema["components"]["schemas"][
        "CropCycleArchiveRequest"
    ]["properties"]
    assert set(request_properties) == {"expected_version"}
