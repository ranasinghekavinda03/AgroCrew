"""Opt-in correction integrity/concurrency checks for disposable PostgreSQL."""
from concurrent.futures import ThreadPoolExecutor
from datetime import date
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
)


pytestmark = pytest.mark.skipif(
    os.environ.get("RUN_POSTGRES_INTEGRATION") != "1",
    reason="Set RUN_POSTGRES_INTEGRATION=1 only for a verified disposable PostgreSQL database.",
)


def _request() -> CropObservationCorrectionCreate:
    return CropObservationCorrectionCreate(
        supersedes_correction_id=None,
        observation_date="2026-11-30",
        category="growth",
        notes="Concurrent corrected snapshot",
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
