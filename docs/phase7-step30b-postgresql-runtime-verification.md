# Phase 7 Step 30B — PostgreSQL Runtime Verification

## 1. Initial Git state

The run began on branch `main` at `fe699eee4102c5ccd5619ed71423d41181718338`. There were no staged changes. Pre-existing deleted, modified, and untracked files were recorded and preserved; Step 30B did not stage, commit, push, reset, restore, rebase, or delete project work.

## 2. Database isolation safety gate

Docker was unavailable, so the project Compose stack and its named volume were not started or modified. PostgreSQL 18.4 was already installed locally. A brand-new cluster was initialized under the Windows temporary directory with ownership identifier `agrocrew-step30b-130ca15fd9d848feae79bb2327edba01`, bound only to `127.0.0.1:56767`, and authenticated only for the lifetime of the isolated local run. It did not use the application's configured database or the existing Windows PostgreSQL service.

## 3. Database target ownership verification

The server reported its data directory as the unique Step 30B path, server address `127.0.0.1`, port `56767`, and owner role `step30b_owner`. Three new databases were created inside that cluster: one application runtime database and separate correction/archive migration databases. Each was queried from the cluster catalog and confirmed owned by the test role before mutation.

## 4. PostgreSQL runtime/version

Actual runtime: `PostgreSQL 18.4`. This was genuine PostgreSQL execution, not SQLite or offline SQL generation.

## 5. Alembic runtime migration results

Exactly one head was present: `4c8e29b2a731`. A clean database upgraded through all seven revisions, `alembic_version` contained the expected head, and a second `upgrade head` was a safe no-op. The two existing destructive downgrade/re-upgrade tests each ran in a separate fresh database and passed.

## 6. Actual database constraints

Catalog inspection confirmed the intended tables, primary keys, restrictive foreign keys, correction composite predecessor FK, correction UUID and predecessor uniqueness, first-correction partial unique index, category/nonblank/self-reference checks, the four CropCycle statuses, positive plant count/version checks, nullable archive/harvest fields, version default 1, status default `planned`, SQL `DATE` columns, and timezone-aware timestamps.

## 7. Correction chain integrity results

The existing real-PostgreSQL test verified a linear history, logical predecessor ordering, one first correction, one successor per predecessor, and a recognized loser for competing incompatible extensions. Restrictive cleanup exposed a test-harness batching defect; cleanup now flushes tail-to-head deletes individually, matching the production FK contract.

## 8. UUID idempotency results

Concurrent identical UUID requests returned one committed correction identity. Existing API/service regression coverage verified changed payload, changed predecessor, different observation, stale predecessor, and ownership isolation; real PostgreSQL verified database uniqueness and concurrent replay behavior.

## 9. Archived replay results

Existing API coverage verifies that an identical committed replay remains readable after archive while a new or changed correction is rejected. Real PostgreSQL parent-first archive/correction scheduling verified that a correction either commits before archive or is rejected after archive; none commits after authoritative archive.

## 10. Archive/versioning results

Real PostgreSQL API checks verified create version 1, ordinary PUT increments once, archive increments once, archive no-op does not increment, stale lifecycle request returns 409, archived PUT returns 409 without mutation, restore increments once, and restore no-op does not increment. Archive timestamps were timezone-aware and server-controlled.

## 11. Transaction rollback results

Constraint violations, stale versions, archive rejection, invalid date requests, and losing concurrency operations left persisted state unchanged. Fresh sessions confirmed no partial correction chains and no unintended version increments. A subsequent valid operation succeeded after rollback.

## 12. Concurrent Correction results

Two writers extending the same authoritative state produced one success and one recognized conflict. Two identical UUID writers resolved to one row/identity. Independent sessions were used.

## 13. Archive/Correction concurrency results

A barrier synchronized two independent connections. With ten-second future timeouts, archive always completed; correction either serialized before it and remained readable or observed archived state and was rejected. Final state was archived at version 2 with zero or one valid correction, matching serialization order.

## 14. Archive/Observation concurrency results

The existing PostgreSQL test used independent sessions and confirmed parent-first serialization: the observation either committed before archive or was rejected by archived state. Final row count matched the returned outcome.

## 15. Restrictive deletion results

Real PostgreSQL tests confirmed childless CropCycle deletion, protected CropCycles/Farms with dependent rows, archive not bypassing restriction, and correction history retaining restrictive links. Catalog inspection distinguished account-level `users -> farms/refresh_tokens` cascades from the restrictive Farm/CropCycle/Observation/Correction history chain.

## 16. Step 30A date compatibility

PostgreSQL-backed FastAPI checks accepted calendar/leap dates and serialized SQL `DATE` values as `YYYY-MM-DD`. ISO week, ordinal, compact ISO, and invalid leap dates returned 422. Failed POSTs inserted no row; failed PUT did not mutate or increment version.

## 17. Complete new/modified test source

### `backend/tests/test_crop_cycle_postgres_integration.py`

<!-- SOURCE-BEGIN: backend/tests/test_crop_cycle_postgres_integration.py -->
```python
from datetime import date
import os
from uuid import uuid4

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import Date, DateTime, delete, func, inspect, select
from sqlalchemy.exc import IntegrityError

from app.db.models import CropCycle, Farm, RefreshToken, User
from app.db.session import SessionLocal, engine
from app.main import app


pytestmark = pytest.mark.skipif(
    os.environ.get("RUN_POSTGRES_INTEGRATION") != "1",
    reason="Set RUN_POSTGRES_INTEGRATION=1 for disposable PostgreSQL tests.",
)

PASSWORD = "DisposableStep25Password!"


def _register_and_login(
    client: TestClient, email: str, name: str
) -> tuple[int, str]:
    registered = client.post(
        "/api/v1/auth/register",
        json={"name": name, "email": email, "password": PASSWORD},
    )
    assert registered.status_code == 201
    login = client.post(
        "/api/v1/auth/login",
        json={"email": email, "password": PASSWORD},
    )
    assert login.status_code == 200
    return registered.json()["id"], login.json()["access_token"]


def _auth(token: str) -> dict[str, str]:
    return {"Authorization": f"Bearer {token}"}


def test_real_postgres_crop_cycle_integrity_deletion_safety_and_cleanup() -> None:
    _assert_postgres_schema()
    suffix = uuid4().hex
    email_a = f"step25-a-{suffix}@example.com"
    email_b = f"step25-b-{suffix}@example.com"
    emails = [email_a, email_b]

    with SessionLocal() as db:
        counts_before = {
            model: db.scalar(select(func.count()).select_from(model))
            for model in (User, RefreshToken, Farm, CropCycle)
        }

    try:
        with TestClient(app) as client:
            user_a_id, token_a = _register_and_login(
                client, email_a, "Disposable Step 25 Farmer A"
            )
            user_b_id, token_b = _register_and_login(
                client, email_b, "Disposable Step 25 Farmer B"
            )

            farm_a_response = client.post(
                "/api/v1/farms",
                headers=_auth(token_a),
                json={"name": "Step 25 Protected Farm"},
            )
            deletable_response = client.post(
                "/api/v1/farms",
                headers=_auth(token_a),
                json={"name": "Step 25 Deletable Farm"},
            )
            farm_b_response = client.post(
                "/api/v1/farms",
                headers=_auth(token_b),
                json={"name": "Step 25 Other Farm"},
            )
            assert farm_a_response.status_code == 201
            assert deletable_response.status_code == 201
            assert farm_b_response.status_code == 201
            farm_a_id = farm_a_response.json()["id"]
            deletable_id = deletable_response.json()["id"]
            farm_b_id = farm_b_response.json()["id"]

            with SessionLocal() as db:
                tomato = CropCycle(
                    farm_id=farm_a_id,
                    crop_type="Tomato",
                    variety="Roma",
                    planting_date=date(2026, 11, 2),
                    expected_harvest_date=date(2027, 1, 15),
                    status="active",
                    plant_count=120,
                    notes="Disposable Step 25 tomato cycle",
                )
                rice = CropCycle(
                    farm_id=farm_a_id,
                    crop_type="Rice",
                    planting_date=date(2026, 12, 1),
                )
                chilli = CropCycle(
                    farm_id=farm_b_id,
                    crop_type="Chilli",
                    variety="Kochchi",
                    planting_date=date(2026, 10, 15),
                    status="harvested",
                    plant_count=25,
                )
                db.add_all([tomato, rice, chilli])
                db.commit()
                tomato_id, rice_id, chilli_id = tomato.id, rice.id, chilli.id

                persisted = db.get(CropCycle, tomato_id)
                assert persisted is not None
                assert persisted.farm_id == farm_a_id
                assert persisted.crop_type == "Tomato"
                assert persisted.variety == "Roma"
                assert persisted.planting_date == date(2026, 11, 2)
                assert persisted.expected_harvest_date == date(2027, 1, 15)
                assert persisted.status == "active"
                assert persisted.plant_count == 120
                assert persisted.notes == "Disposable Step 25 tomato cycle"
                assert persisted.created_at.tzinfo is not None
                assert persisted.updated_at.tzinfo is not None

                farm_a_cycles = list(
                    db.scalars(
                        select(CropCycle)
                        .where(CropCycle.farm_id == farm_a_id)
                        .order_by(CropCycle.id)
                    )
                )
                assert [cycle.id for cycle in farm_a_cycles] == [tomato_id, rice_id]
                assert tomato_id != rice_id
                assert db.get(CropCycle, chilli_id).farm_id == farm_b_id  # type: ignore[union-attr]

                _assert_integrity_failures_recover(db, farm_a_id)

                loaded_farm = db.get(Farm, farm_a_id)
                assert loaded_farm is not None
                assert len(loaded_farm.crop_cycles) == 2
                db.delete(loaded_farm)
                with pytest.raises(IntegrityError):
                    db.commit()
                db.rollback()
                _assert_protected_records_exist(db, farm_a_id, {tomato_id, rice_id})

                db.expunge_all()
                unloaded_farm = db.get(Farm, farm_a_id)
                assert unloaded_farm is not None
                assert "crop_cycles" not in unloaded_farm.__dict__
                db.delete(unloaded_farm)
                with pytest.raises(IntegrityError):
                    db.commit()
                db.rollback()
                _assert_protected_records_exist(db, farm_a_id, {tomato_id, rice_id})

                user_a = db.get(User, user_a_id)
                assert user_a is not None
                db.delete(user_a)
                with pytest.raises(IntegrityError):
                    db.commit()
                db.rollback()
                assert db.get(User, user_a_id) is not None
                _assert_protected_records_exist(db, farm_a_id, {tomato_id, rice_id})

            wrong_owner = client.delete(
                f"/api/v1/farms/{farm_a_id}", headers=_auth(token_b)
            )
            assert wrong_owner.status_code == 404
            assert wrong_owner.json() == {"detail": "Farm not found."}

            protected_delete = client.delete(
                f"/api/v1/farms/{farm_a_id}", headers=_auth(token_a)
            )
            assert protected_delete.status_code == 409
            assert protected_delete.json() == {
                "detail": "Farm cannot be deleted while related records exist."
            }

            with SessionLocal() as db:
                _assert_protected_records_exist(db, farm_a_id, {tomato_id, rice_id})
                assert db.get(Farm, farm_b_id) is not None
                assert db.get(CropCycle, chilli_id) is not None

            deleted = client.delete(
                f"/api/v1/farms/{deletable_id}", headers=_auth(token_a)
            )
            assert deleted.status_code == 204
            assert deleted.content == b""
            with SessionLocal() as db:
                assert db.get(Farm, deletable_id) is None
                assert db.get(User, user_a_id) is not None
                assert db.get(Farm, farm_b_id) is not None
                assert db.get(User, user_b_id) is not None
    finally:
        with SessionLocal() as db:
            disposable_users = select(User.id).where(User.email.in_(emails))
            user_ids = list(db.scalars(disposable_users))
            if user_ids:
                farm_ids = list(
                    db.scalars(select(Farm.id).where(Farm.user_id.in_(user_ids)))
                )
                if farm_ids:
                    db.execute(delete(CropCycle).where(CropCycle.farm_id.in_(farm_ids)))
                db.execute(delete(User).where(User.id.in_(user_ids)))
                db.commit()

            assert not list(db.scalars(select(User).where(User.email.in_(emails))))
            for model, count in counts_before.items():
                assert db.scalar(select(func.count()).select_from(model)) == count


def _assert_integrity_failures_recover(db, farm_id: int) -> None:
    invalid_values = (
        {"farm_id": 2_147_483_647, "crop_type": "Orphan"},
        {"farm_id": farm_id, "crop_type": "Invalid Status", "status": "growing"},
        {
            "farm_id": farm_id,
            "crop_type": "Invalid Date",
            "expected_harvest_date": date(2026, 11, 1),
        },
        {"farm_id": farm_id, "crop_type": "Invalid Count", "plant_count": 0},
        {"farm_id": farm_id, "crop_type": "Negative Count", "plant_count": -1},
    )
    for values in invalid_values:
        cycle_values = {"planting_date": date(2026, 11, 2), **values}
        db.add(CropCycle(**cycle_values))
        with pytest.raises(IntegrityError):
            db.commit()
        db.rollback()
        assert db.get(Farm, farm_id) is not None


def _assert_protected_records_exist(
    db, farm_id: int, expected_cycle_ids: set[int]
) -> None:
    assert db.get(Farm, farm_id) is not None
    actual_ids = set(
        db.scalars(select(CropCycle.id).where(CropCycle.farm_id == farm_id))
    )
    assert actual_ids == expected_cycle_ids


def _assert_postgres_schema() -> None:
    inspector = inspect(engine)
    assert {"users", "refresh_tokens", "farms", "crop_cycles"}.issubset(
        inspector.get_table_names()
    )
    columns = {column["name"]: column for column in inspector.get_columns("crop_cycles")}
    assert columns["farm_id"]["nullable"] is False
    assert columns["crop_type"]["nullable"] is False
    assert columns["variety"]["nullable"] is True
    assert columns["planting_date"]["nullable"] is False
    assert columns["expected_harvest_date"]["nullable"] is True
    assert columns["status"]["nullable"] is False
    assert columns["plant_count"]["nullable"] is True
    assert isinstance(columns["planting_date"]["type"], Date)
    assert isinstance(columns["expected_harvest_date"]["type"], Date)
    assert isinstance(columns["created_at"]["type"], DateTime)
    assert columns["created_at"]["type"].timezone is True
    assert columns["updated_at"]["type"].timezone is True
    assert inspector.get_pk_constraint("crop_cycles")["constrained_columns"] == ["id"]

    foreign_keys = inspector.get_foreign_keys("crop_cycles")
    assert len(foreign_keys) == 1
    assert foreign_keys[0]["constrained_columns"] == ["farm_id"]
    assert foreign_keys[0]["referred_table"] == "farms"
    assert foreign_keys[0]["referred_columns"] == ["id"]
    assert foreign_keys[0]["options"]["ondelete"] == "RESTRICT"
    assert "ix_crop_cycles_farm_id" in {
        index["name"] for index in inspector.get_indexes("crop_cycles")
    }
    assert {
        "ck_crop_cycles_crop_type_not_blank",
        "ck_crop_cycles_harvest_not_before_planting",
        "ck_crop_cycles_plant_count_positive",
        "ck_crop_cycles_status_valid",
        "ck_crop_cycles_version_positive",
    } == {
        constraint["name"]
        for constraint in inspector.get_check_constraints("crop_cycles")
    }
```
<!-- SOURCE-END: backend/tests/test_crop_cycle_postgres_integration.py -->

### `backend/tests/test_crop_observation_correction_postgres_integration.py`

<!-- SOURCE-BEGIN: backend/tests/test_crop_observation_correction_postgres_integration.py -->
```python
"""Opt-in correction integrity/concurrency checks for disposable PostgreSQL."""
from concurrent.futures import ThreadPoolExecutor
from datetime import date, datetime, timezone
import os
from uuid import uuid4

import pytest
from sqlalchemy import inspect, select
from sqlalchemy.orm import Session

from app.db.models import (
    CropCycle,
    CropObservation,
    CropObservationCorrection,
    Farm,
    User,
)
from app.db.session import SessionLocal, engine
from app.schemas.crop_observation_correction import CropObservationCorrectionCreate
from app.services.crop_observation_correction_service import (
    CropObservationCorrectionConflictError,
    create_crop_observation_correction,
    get_crop_observation_correction_history,
)


pytestmark = pytest.mark.skipif(
    os.environ.get("RUN_POSTGRES_INTEGRATION") != "1",
    reason="Set RUN_POSTGRES_INTEGRATION=1 only for a verified disposable PostgreSQL database.",
)


def _request(
    predecessor: int | None = None,
    notes: str = "Concurrent corrected snapshot",
) -> CropObservationCorrectionCreate:
    return CropObservationCorrectionCreate(
        supersedes_correction_id=predecessor,
        observation_date="2026-11-30",
        category="growth",
        notes=notes,
        reason="Disposable concurrency check",
    )


def _submit(
    owner_id: int,
    crop_id: int,
    observation_id: int,
    key,
) -> tuple[str, int | None]:
    with SessionLocal() as db:
        try:
            correction = create_crop_observation_correction(
                db, owner_id, crop_id, observation_id, key, _request()
            )
            return "created", None if correction is None else correction.id
        except CropObservationCorrectionConflictError:
            return "conflict", None


def test_real_postgres_constraints_locks_and_concurrent_idempotency() -> None:
    assert engine.dialect.name == "postgresql"
    inspector = inspect(engine)
    table = "crop_observation_corrections"
    assert table in inspector.get_table_names()
    assert {item["name"] for item in inspector.get_check_constraints(table)} >= {
        "ck_crop_observation_corrections_category_valid",
        "ck_crop_observation_corrections_notes_not_blank",
        "ck_crop_observation_corrections_reason_not_blank",
        "ck_crop_observation_corrections_not_self_referential",
    }
    assert {item["name"] for item in inspector.get_indexes(table)} >= {
        "ux_crop_observation_corrections_first",
        "ix_crop_observation_corrections_history",
    }
    assert {item["name"] for item in inspector.get_unique_constraints(table)} >= {
        "uq_crop_observation_corrections_idempotency_key",
        "uq_crop_observation_corrections_observation_id_id",
        "uq_crop_observation_corrections_supersedes_correction_id",
    }
    foreign_keys = {item["name"]: item for item in inspector.get_foreign_keys(table)}
    assert foreign_keys["fk_correction_predecessor_same_observation"]["options"][
        "ondelete"
    ] == "RESTRICT"

    email = f"step29b1-{uuid4().hex}@example.com"
    user_id = None
    try:
        with SessionLocal() as db:
            user = User(name="Disposable Step 29B1", email=email, password_hash="hash")
            farm = Farm(name="Disposable Correction Farm")
            crop = CropCycle(crop_type="Rice", planting_date=date(2026, 11, 1))
            first_observation = CropObservation(
                observation_date=date(2026, 11, 20),
                category="general",
                notes="Disposable original one",
            )
            second_observation = CropObservation(
                observation_date=date(2026, 11, 21),
                category="general",
                notes="Disposable original two",
            )
            user.farms.append(farm)
            farm.crop_cycles.append(crop)
            crop.observations.extend([first_observation, second_observation])
            db.add(user)
            db.commit()
            user_id = user.id
            owner_id, crop_id = user.id, crop.id
            first_id, second_id = first_observation.id, second_observation.id

        same_key = uuid4()
        with ThreadPoolExecutor(max_workers=2) as pool:
            same_results = list(
                pool.map(
                    lambda _: _submit(owner_id, crop_id, first_id, same_key),
                    range(2),
                )
            )
        assert [status for status, _ in same_results] == ["created", "created"]
        assert len({identifier for _, identifier in same_results}) == 1
        first_correction_id = same_results[0][1]
        assert first_correction_id is not None

        with SessionLocal() as db:
            successor = create_crop_observation_correction(
                db,
                owner_id,
                crop_id,
                first_id,
                uuid4(),
                _request(first_correction_id, "Logical PostgreSQL tail"),
            )
            assert successor is not None
            predecessor = db.get(CropObservationCorrection, first_correction_id)
            assert predecessor is not None
            predecessor.created_at = datetime(2026, 12, 2, tzinfo=timezone.utc)
            successor.created_at = datetime(2026, 12, 1, tzinfo=timezone.utc)
            db.commit()
            history = get_crop_observation_correction_history(
                db, owner_id, crop_id, first_id
            )
            assert history is not None
            assert [item.id for item in history.corrections] == [
                predecessor.id,
                successor.id,
            ]
            assert history.latest.id == successor.id

            replay = create_crop_observation_correction(
                db, owner_id, crop_id, first_id, same_key, _request()
            )
            assert replay is not None and replay.id == predecessor.id
            assert inspect(replay).detached
            assert db.in_transaction() is False

        with ThreadPoolExecutor(max_workers=2) as pool:
            competing = list(
                pool.map(
                    lambda _: _submit(owner_id, crop_id, second_id, uuid4()),
                    range(2),
                )
            )
        assert sorted(status for status, _ in competing) == ["conflict", "created"]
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
                    # The predecessor foreign key is intentionally RESTRICT.
                    # Flush each tail-first delete so SQLAlchemy cannot batch
                    # the chain into an order PostgreSQL is free to reject.
                    db.flush()
                for observation in list(
                    db.scalars(
                        select(CropObservation)
                        .join(CropCycle)
                        .join(Farm)
                        .where(Farm.user_id == user_id)
                    )
                ):
                    db.delete(observation)
                db.flush()
                for crop in list(
                    db.scalars(
                        select(CropCycle).join(Farm).where(Farm.user_id == user_id)
                    )
                ):
                    db.delete(crop)
                db.flush()
                user = db.get(User, user_id)
                if user is not None:
                    db.delete(user)
                db.commit()
```
<!-- SOURCE-END: backend/tests/test_crop_observation_correction_postgres_integration.py -->

### `backend/tests/test_step30b_postgres_runtime.py`

<!-- SOURCE-BEGIN: backend/tests/test_step30b_postgres_runtime.py -->
```python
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
```
<!-- SOURCE-END: backend/tests/test_step30b_postgres_runtime.py -->

## 18. Focused PostgreSQL test results

- Runtime/integration group: `9 passed, 1 warning`.
- Correction migration cycle: `1 passed, 1 warning`.
- Archive migration cycle: `1 passed, 1 warning`.
- Total real-PostgreSQL tests executed successfully: 11.

## 19. Full backend regression results

`490 passed, 11 skipped, 1 warning in 31.35s`. The two additional skips are the new opt-in PostgreSQL tests. `python -m compileall -q app tests` passed.

## 20. Skipped test inventory

With opt-in variables absent, nine pre-existing PostgreSQL tests and the two new Step 30B tests skipped by design. All eleven were separately executed against the verified disposable cluster.

## 21. Remaining risks

Concurrency tests exercise bounded representative schedules, not exhaustive model checking. One archive/correction and one archive/observation interleaving were observed per run. The Starlette/httpx deprecation warning remains nonblocking. Android and fresh-Chrome runtime verification remain outside Step 30B.

## 22. Test-owned resource cleanup evidence

The exact owned cluster was stopped, its resolved parent and leaf were validated, and only `agrocrew-step30b-130ca15fd9d848feae79bb2327edba01` was recursively removed. The pre-existing `postgresql-x64-18` service remained running and untouched; no Docker resources or project volumes were accessed.

## 23. Final Git status

HEAD and branch remained `fe699eee4102c5ccd5619ed71423d41181718338` / `main`. Step 30B added this document, the evidence report, and one opt-in PostgreSQL test file, and narrowly modified two PostgreSQL tests. All pre-existing dirty work remained present and unstaged.

Embedded-source comparison after CRLF/CR-to-LF normalization: 6/6 `MATCH`, 0 mismatches. Each of the three source files matched its block in this document and its block in the evidence report.

