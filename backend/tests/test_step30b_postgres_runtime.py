"""Step 30B opt-in API and concurrency checks for disposable PostgreSQL."""

from concurrent.futures import ThreadPoolExecutor
from datetime import date
import os
from threading import Barrier
from uuid import uuid4

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import delete, func, select

from app.db.models import (
    CropCycle,
    CropObservation,
    CropObservationCorrection,
    Farm,
    RefreshToken,
    User,
)
from app.db.session import SessionLocal, engine
from app.main import app
from app.schemas.crop_observation_correction import CropObservationCorrectionCreate
from app.services.crop_cycle_service import (
    CropCycleVersionConflictError,
    set_user_crop_cycle_archive_state,
)
from app.services.crop_observation_correction_service import (
    CropObservationCorrectionArchivedError,
    create_crop_observation_correction,
)


pytestmark = pytest.mark.skipif(
    os.environ.get("RUN_POSTGRES_INTEGRATION") != "1",
    reason="Set RUN_POSTGRES_INTEGRATION=1 only for a verified disposable PostgreSQL database.",
)

PASSWORD = "DisposableStep30BPassword!"


def _headers(token: str) -> dict[str, str]:
    return {"Authorization": f"Bearer {token}"}


def test_real_postgres_strict_dates_and_lifecycle_version_contract() -> None:
    assert engine.dialect.name == "postgresql"
    email = f"step30b-date-{uuid4().hex}@example.com"
    user_id = farm_id = crop_id = None

    try:
        with TestClient(app) as client:
            registered = client.post(
                "/api/v1/auth/register",
                json={"name": "Step 30B Date", "email": email, "password": PASSWORD},
            )
            assert registered.status_code == 201
            user_id = registered.json()["id"]
            login = client.post(
                "/api/v1/auth/login",
                json={"email": email, "password": PASSWORD},
            )
            assert login.status_code == 200
            headers = _headers(login.json()["access_token"])
            farm = client.post(
                "/api/v1/farms", headers=headers, json={"name": "Step 30B Farm"}
            )
            assert farm.status_code == 201
            farm_id = farm.json()["id"]

            valid = {
                "farm_id": farm_id,
                "crop_type": "Rice",
                "planting_date": "2024-02-29",
                "expected_harvest_date": "2026-12-31",
                "status": "active",
            }
            created = client.post("/api/v1/crops", headers=headers, json=valid)
            assert created.status_code == 201
            crop_id = created.json()["id"]
            assert created.json()["planting_date"] == "2024-02-29"
            assert created.json()["version"] == 1

            with SessionLocal() as db:
                count_before = db.scalar(select(func.count()).select_from(CropCycle))

            for invalid in ("2026-W50-4", "2026-344", "20261210", "2025-02-29"):
                rejected = client.post(
                    "/api/v1/crops",
                    headers=headers,
                    json={**valid, "planting_date": invalid},
                )
                assert rejected.status_code == 422

            with SessionLocal() as db:
                assert db.scalar(select(func.count()).select_from(CropCycle)) == count_before

            updated = client.put(
                f"/api/v1/crops/{crop_id}",
                headers=headers,
                json={
                    "crop_type": "Rice Updated",
                    "planting_date": "2026-12-10",
                    "expected_harvest_date": None,
                    "status": "harvested",
                },
            )
            assert updated.status_code == 200
            assert updated.json()["planting_date"] == "2026-12-10"
            assert updated.json()["version"] == 2

            rejected_put = client.put(
                f"/api/v1/crops/{crop_id}",
                headers=headers,
                json={
                    "crop_type": "Must Not Persist",
                    "planting_date": "2026-W50-4",
                    "status": "cancelled",
                },
            )
            assert rejected_put.status_code == 422
            unchanged = client.get(f"/api/v1/crops/{crop_id}", headers=headers)
            assert unchanged.status_code == 200
            assert unchanged.json() == updated.json()

            archived = client.put(
                f"/api/v1/crops/{crop_id}/archive",
                headers=headers,
                json={"expected_version": 2},
            )
            assert archived.status_code == 200
            assert archived.json()["version"] == 3
            assert archived.json()["archived_at"] is not None

            archive_noop = client.put(
                f"/api/v1/crops/{crop_id}/archive",
                headers=headers,
                json={"expected_version": 3},
            )
            assert archive_noop.status_code == 200
            assert archive_noop.json()["version"] == 3
            assert archive_noop.json()["archived_at"] == archived.json()["archived_at"]
            assert client.put(
                f"/api/v1/crops/{crop_id}/archive",
                headers=headers,
                json={"expected_version": 2},
            ).status_code == 409
            assert client.put(
                f"/api/v1/crops/{crop_id}",
                headers=headers,
                json={
                    "crop_type": "Archived Change",
                    "planting_date": "2026-12-10",
                    "status": "active",
                },
            ).status_code == 409

            restored = client.request(
                "DELETE",
                f"/api/v1/crops/{crop_id}/archive",
                headers=headers,
                json={"expected_version": 3},
            )
            assert restored.status_code == 200
            assert restored.json()["version"] == 4
            assert restored.json()["archived_at"] is None
            restore_noop = client.request(
                "DELETE",
                f"/api/v1/crops/{crop_id}/archive",
                headers=headers,
                json={"expected_version": 4},
            )
            assert restore_noop.status_code == 200
            assert restore_noop.json()["version"] == 4
    finally:
        if user_id is not None:
            with SessionLocal() as db:
                db.execute(delete(CropCycle).where(CropCycle.id == crop_id))
                db.execute(delete(RefreshToken).where(RefreshToken.user_id == user_id))
                db.execute(delete(Farm).where(Farm.user_id == user_id))
                db.execute(delete(User).where(User.id == user_id))
                db.commit()


def test_real_postgres_parent_first_concurrency_schedules_are_bounded() -> None:
    assert engine.dialect.name == "postgresql"
    email = f"step30b-race-{uuid4().hex}@example.com"
    user_id = None

    try:
        with SessionLocal() as db:
            user = User(name="Step 30B Race", email=email, password_hash="hash")
            farm = Farm(name="Step 30B Race Farm")
            correction_crop = CropCycle(crop_type="Rice", planting_date=date(2026, 12, 1))
            archive_crop = CropCycle(crop_type="Maize", planting_date=date(2026, 12, 1))
            observation = CropObservation(
                observation_date=date(2026, 12, 2),
                category="general",
                notes="Race base observation",
            )
            user.farms.append(farm)
            farm.crop_cycles.extend([correction_crop, archive_crop])
            correction_crop.observations.append(observation)
            db.add(user)
            db.commit()
            user_id = user.id
            correction_crop_id = correction_crop.id
            archive_crop_id = archive_crop.id
            observation_id = observation.id

        start = Barrier(2, timeout=5)

        def archive_for_correction_race() -> str:
            start.wait()
            with SessionLocal() as db:
                set_user_crop_cycle_archive_state(
                    db, user_id, correction_crop_id, expected_version=1, archived=True
                )
                return "archived"

        def correct() -> str:
            start.wait()
            with SessionLocal() as db:
                try:
                    create_crop_observation_correction(
                        db,
                        user_id,
                        correction_crop_id,
                        observation_id,
                        uuid4(),
                        CropObservationCorrectionCreate(
                            supersedes_correction_id=None,
                            observation_date="2026-12-02",
                            category="growth",
                            notes="Bounded race correction",
                            reason="Step 30B serialization",
                        ),
                    )
                    return "created"
                except CropObservationCorrectionArchivedError:
                    return "archived"

        with ThreadPoolExecutor(max_workers=2) as pool:
            archive_future = pool.submit(archive_for_correction_race)
            correction_future = pool.submit(correct)
            race_results = [archive_future.result(timeout=10), correction_future.result(timeout=10)]
        assert race_results[0] == "archived"
        assert race_results[1] in {"created", "archived"}

        with SessionLocal() as db:
            persisted = db.get(CropCycle, correction_crop_id)
            assert persisted is not None
            assert persisted.archived_at is not None
            assert persisted.version == 2
            correction_count = db.scalar(
                select(func.count())
                .select_from(CropObservationCorrection)
                .where(CropObservationCorrection.observation_id == observation_id)
            )
            assert correction_count == (1 if race_results[1] == "created" else 0)

        archive_start = Barrier(2, timeout=5)

        def competing_archive() -> str:
            archive_start.wait()
            with SessionLocal() as db:
                try:
                    set_user_crop_cycle_archive_state(
                        db, user_id, archive_crop_id, expected_version=1, archived=True
                    )
                    return "archived"
                except CropCycleVersionConflictError:
                    return "stale"

        with ThreadPoolExecutor(max_workers=2) as pool:
            futures = [pool.submit(competing_archive) for _ in range(2)]
            archive_results = [future.result(timeout=10) for future in futures]
        assert sorted(archive_results) == ["archived", "stale"]
        with SessionLocal() as db:
            persisted = db.get(CropCycle, archive_crop_id)
            assert persisted is not None
            assert persisted.archived_at is not None
            assert persisted.version == 2
    finally:
        if user_id is not None:
            with SessionLocal() as db:
                corrections = list(
                    db.scalars(
                        select(CropObservationCorrection)
                        .join(CropObservation)
                        .join(CropCycle)
                        .join(Farm)
                        .where(Farm.user_id == user_id)
                        .order_by(CropObservationCorrection.id.desc())
                    )
                )
                for correction in corrections:
                    db.delete(correction)
                    db.flush()
                db.execute(
                    delete(CropObservation).where(
                        CropObservation.crop_cycle_id.in_(
                            select(CropCycle.id)
                            .join(Farm)
                            .where(Farm.user_id == user_id)
                        )
                    )
                )
                db.execute(
                    delete(CropCycle).where(
                        CropCycle.farm_id.in_(
                            select(Farm.id).where(Farm.user_id == user_id)
                        )
                    )
                )
                db.execute(delete(Farm).where(Farm.user_id == user_id))
                db.execute(delete(User).where(User.id == user_id))
                db.commit()
