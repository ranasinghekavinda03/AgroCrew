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
