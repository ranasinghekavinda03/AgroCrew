# AgroCrew Step 30B — Isolated PostgreSQL Runtime and Concurrency Verification Report

## 1. Executive Summary

Step 30B completed genuine PostgreSQL 18.4 migration, constraint, API, rollback, deletion, and bounded concurrency verification in an agent-owned disposable cluster. Eleven PostgreSQL tests passed. Verdict: **PASS WITH WARNINGS**, because representative races cannot prove every possible schedule and a nonblocking dependency deprecation warning remains.

## 2. Initial Repository State

- HEAD: `fe699eee4102c5ccd5619ed71423d41181718338`
- Branch: `main`
- Staged changes: none
- Historical reported HEAD was stale because four Step 30A commits already existed.
- Pre-existing user work included four deleted evidence files, modified README/handover/Step 29B1 documentation, and multiple untracked Step 29 artifacts. It was preserved.

## 3. Database Isolation Safety Gate

Docker was unavailable and the project Compose stack was not touched. A new PostgreSQL cluster was initialized from the already-installed PostgreSQL binaries. No application/default URL, existing database, existing Windows service data directory, Docker volume, or user record was accessed.

## 4. Disposable Environment Details

Ownership identifier: `agrocrew-step30b-130ca15fd9d848feae79bb2327edba01`. Binding: localhost-only `127.0.0.1:56767`. Storage: newly generated Windows temp directory with no bind mount or named volume. Databases: isolated application, correction-migration, and archive-migration targets. Catalog queries confirmed their owner and server data directory. No password or application secret is recorded here.

## 5. Actual PostgreSQL Runtime Version

`postgres (PostgreSQL) 18.4`.

## 6. Alembic Migration Execution

The chain `b47e685c1eac -> 964f94064aa3 -> 8023513d143e -> 2a688eee651b -> 7c4f1e8a9b2d -> 91d6c2f47a10 -> 4c8e29b2a731` upgraded a clean database. One head existed; the version table recorded `4c8e29b2a731`; rerunning at head succeeded. Dedicated correction and archive downgrade/re-upgrade tests passed in separate databases.

## 7. Schema and Constraint Verification

Runtime catalogs confirmed all expected application tables, indexes, PKs, FKs, unique constraints, partial first-correction index, nonblank/category/status checks, self-reference prevention, positive version/count checks, defaults, nullable columns, SQL dates, and timezone-aware timestamps.

## 8. CropCycle Version and Archive State

Create=1; valid ordinary PUT=2; archive=3; archive no-op=3; stale lifecycle=409; archived PUT=409 and unchanged; restore=4; restore no-op=4. The four statuses remained `planned`, `active`, `harvested`, and `cancelled`.

## 9. Observation and Correction Foreign Keys

`crop_observations.crop_cycle_id`, correction base-observation FK, and composite predecessor FK all reported `ON DELETE RESTRICT`. The predecessor composite FK also enforces same-observation ancestry.

## 10. Correction Chain Integrity

Real PostgreSQL preserved one linear chain, one first correction, one successor per predecessor, logical chain ordering, and immutable history. The losing incompatible extension received a recognized conflict and left no partial row.

## 11. UUID Idempotency and Archived Replay

Concurrent identical UUID submissions resolved to one committed identity. Archived identical replay and changed/mismatched/foreign-key cases remain covered by the passing API/service suite; the real runtime confirmed the underlying global UUID uniqueness and rollback behavior.

## 12. Concurrent Correction Requests

Independent connections competed for one correction position. Exactly one incompatible extension succeeded and the loser conflicted. An identical-key race returned the same row to both callers. No broken chain remained.

## 13. Archive versus Correction Concurrency

A two-party barrier released independent sessions together and each future had a ten-second timeout. Archive committed. Correction either committed before archive or observed archived state; final state was archived version 2 and correction count matched the serialized result.

## 14. Archive versus Observation Concurrency

The existing PostgreSQL test verified the same parent-first lock: observation either committed before archive or was rejected afterward. The final persisted count exactly matched the result and no deadlock occurred in the tested schedule.

## 15. Competing Archive/Restore Operations

Two same-version archive writers were barrier synchronized: one archived and one returned stale, leaving version 2. Sequential real-PostgreSQL lifecycle checks verified restore, restore no-op, and stale-version rejection. A simultaneous archive/restore schedule was not exhaustively enumerated and is listed as residual coverage risk.

## 16. Transaction and Rollback Integrity

Validation rejection occurred before mutation; database constraint violations rolled back; duplicate predecessor, stale version, and archived-state rejection left fresh-session state unchanged; valid work succeeded after rollback. No partial correction or accidental lifecycle increment was found.

## 17. Restrictive Deletion Verification

Childless CropCycle deletion succeeded. CropCycles and Farms with history were protected, including after archive. Correction links did not cascade. Account deletion uses explicit cascades only from users to farms/refresh tokens; downstream Farm-to-CropCycle and history links remain restrictive.

## 18. Strict Date Contract Verification

Valid calendar create/PUT succeeded and serialized as ASCII `YYYY-MM-DD`. ISO week, ordinal, compact, and invalid-leap inputs returned 422. Failed POST count stayed unchanged; failed PUT preserved payload, archive state, and version.

## 19. Files Created or Modified

- Modified: `backend/tests/test_crop_cycle_postgres_integration.py`
- Modified: `backend/tests/test_crop_observation_correction_postgres_integration.py`
- Added: `backend/tests/test_step30b_postgres_runtime.py`
- Added: `docs/phase7-step30b-postgresql-runtime-verification.md`
- Added: `AgroCrew-Step-30B-PostgreSQL-Runtime-Verification-Review-Evidence.md`

No production schema, migration, service, or route changed.

## 20. New PostgreSQL Tests

The new module adds strict-date/lifecycle API persistence checks and bounded parent-first concurrency schedules. Two existing test-harness fixes accept the approved version constraint and delete restrictive correction chains deterministically tail-first.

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

## 21. Focused PostgreSQL Test Results

- Combined application runtime suite: `9 passed, 1 warning in 1.65s`.
- Correction migration suite: `1 passed, 1 warning in 3.65s`.
- Archive migration suite: `1 passed, 1 warning in 5.11s`.
- Total: 11 passed against PostgreSQL 18.4.

## 22. Complete Backend Regression

`490 passed, 11 skipped, 1 warning in 31.35s`. The 11 opt-in tests all executed separately against PostgreSQL. Compileall exited 0.

## 23. Alembic Verification Results

`python -m alembic heads` exited 0 and printed only `4c8e29b2a731 (head)`. Clean upgrade, head rerun, catalog version check, and two isolated downgrade/re-upgrade cycles all passed.

## 24. Skipped Test Inventory

Default regression skipped: farm PostgreSQL (2), CropCycle PostgreSQL (2), observation PostgreSQL (1), correction runtime/migration PostgreSQL (2), archive runtime/migration PostgreSQL (2), and Step 30B PostgreSQL (2). Each was explicitly enabled and passed in the disposable environment.

## 25. Exact Commands and Exit Codes

- Initial Git inspection commands: exit 0; `git diff --check` reported only pre-existing LF/CRLF warnings.
- First sandboxed `initdb`: exit 1 because Windows restricted-token re-execution was blocked; no cluster was created. Retried with approved host execution: exit 0.
- `pg_ctl ... -o "-p 56767 -h 127.0.0.1" -w start`: exit 0.
- Three `createdb` operations and ownership/catalog queries: exit 0.
- `python -m alembic heads/history/upgrade head/current/upgrade head`: exit 0.
- Initial seven-test PostgreSQL run: exit 1 with two reproducible harness failures; after narrow test fixes and clean owned-database rebuild, rerun: exit 0, 7 passed.
- Correction and archive migration pytest commands: exit 0, 1 passed each.
- New Step 30B module: exit 0, 2 passed.
- Combined runtime pytest command: exit 0, 9 passed.
- First catalog formatting query: exit 1 after producing table/column evidence because PostgreSQL 18 required an explicit cast for `contype`; corrected read-only query: exit 0.
- `python -m pytest -q -rs`: exit 0, 490 passed/11 skipped.
- `python -m compileall -q app tests`: exit 0.
- Final `python -m alembic heads`: exit 0.
- Exact owned `pg_ctl ... stop` and validated recursive temp cleanup: exit 0.

## 26. Database Cleanup and Data Preservation

The exact resolved temp path matched the ownership identifier and Windows temp parent before deletion. The cluster stopped and the directory was removed. The existing `postgresql-x64-18` service remained `Running`. No existing Docker container, image, network, volume, application database, Tomato CropCycle, or other user record was touched.

## 27. Remaining Risks and Limitations

The tests cover representative synchronized schedules, not all possible interleavings or repeated stress/model checking. A simultaneous archive/restore race remains indirectly covered by locking and stale-version tests rather than a dedicated observed schedule. The Starlette/httpx deprecation warning remains. Android and fresh-Chrome runtime work is out of scope.

## 28. Final Git State

Branch and HEAD remain `main` / `fe699eee4102c5ccd5619ed71423d41181718338`. No staging or Git history mutation occurred. Pre-existing dirty work remains preserved. Only the five Step 30B files listed in section 19 were added/modified by this step.

## 29. Complete Evidence Document Path

`AgroCrew-Step-30B-PostgreSQL-Runtime-Verification-Review-Evidence.md`

Source embedding is validated after file creation by extracting each SOURCE marker block, normalizing CRLF/CR to LF, and comparing it byte-for-byte with its working-tree source.

Exact result: 6/6 `MATCH`, 0 mismatches:

- `docs/phase7-step30b-postgresql-runtime-verification.md` matched all three listed test sources.
- `AgroCrew-Step-30B-PostgreSQL-Runtime-Verification-Review-Evidence.md` matched all three listed test sources.

## 30. Manual Project Actions Required Now

No manual project actions are required. User-directed manual testing remains postponed.

## 31. Final Verdict

**PASS WITH WARNINGS** — required real PostgreSQL migration/runtime verification succeeded with no production integrity defect. Warnings are limited to non-exhaustive concurrency schedule coverage and the existing dependency deprecation warning.

