"""Opt-in archive locking checks for a verified disposable PostgreSQL database."""
from concurrent.futures import ThreadPoolExecutor
from datetime import date
import os
from uuid import uuid4

import pytest
from sqlalchemy import delete, inspect, select

from app.db.models import CropCycle, CropObservation, Farm, User
from app.db.session import SessionLocal, engine
from app.schemas.crop_observation import CropObservationCreate
from app.services.crop_cycle_service import (
    CropCycleVersionConflictError,
    set_user_crop_cycle_archive_state,
)
from app.services.crop_observation_service import (
    CropObservationArchivedError,
    create_crop_observation,
)


pytestmark = pytest.mark.skipif(
    os.environ.get("RUN_POSTGRES_INTEGRATION") != "1",
    reason="Set RUN_POSTGRES_INTEGRATION=1 only for a verified disposable PostgreSQL database.",
)


def test_real_postgres_archive_schema_timestamp_and_lock_serialization() -> None:
    assert engine.dialect.name == "postgresql"
    inspector = inspect(engine)
    columns = {item["name"]: item for item in inspector.get_columns("crop_cycles")}
    assert columns["archived_at"]["nullable"] is True
    assert columns["version"]["nullable"] is False
    assert "ck_crop_cycles_version_positive" in {
        item["name"] for item in inspector.get_check_constraints("crop_cycles")
    }
    assert "ix_crop_cycles_farm_archive_order" in {
        item["name"] for item in inspector.get_indexes("crop_cycles")
    }

    email = f"step29b2-{uuid4().hex}@example.com"
    owner_id = crop_id = None
    try:
        with SessionLocal() as db:
            user = User(name="Disposable Step 29B2", email=email, password_hash="hash")
            farm = Farm(name="Disposable Archive Farm")
            crop = CropCycle(crop_type="Rice", planting_date=date(2026, 12, 1))
            user.farms.append(farm)
            farm.crop_cycles.append(crop)
            db.add(user)
            db.commit()
            owner_id, crop_id = user.id, crop.id

        def archive() -> str:
            with SessionLocal() as db:
                try:
                    result = set_user_crop_cycle_archive_state(
                        db,
                        owner_id,
                        crop_id,
                        expected_version=1,
                        archived=True,
                    )
                    assert result is not None
                    return "archived"
                except CropCycleVersionConflictError:
                    return "stale"

        def observe() -> str:
            with SessionLocal() as db:
                try:
                    result = create_crop_observation(
                        db,
                        owner_id,
                        crop_id,
                        CropObservationCreate(
                            observation_date="2026-12-02",
                            category="general",
                            notes="Serialized disposable write",
                        ),
                    )
                    return "created" if result is not None else "missing"
                except CropObservationArchivedError:
                    return "archived"

        with ThreadPoolExecutor(max_workers=2) as pool:
            outcomes = [pool.submit(archive), pool.submit(observe)]
            results = [item.result() for item in outcomes]
        assert results[0] == "archived"
        assert results[1] in {"created", "archived"}

        with SessionLocal() as db:
            crop = db.get(CropCycle, crop_id)
            assert crop is not None
            assert crop.archived_at is not None
            assert crop.archived_at.tzinfo is not None
            assert crop.version == 2
            count = len(list(db.scalars(select(CropObservation).where(
                CropObservation.crop_cycle_id == crop_id
            ))))
            assert count == (1 if results[1] == "created" else 0)
    finally:
        if owner_id is not None:
            with SessionLocal() as db:
                db.execute(
                    delete(CropObservation).where(
                        CropObservation.crop_cycle_id == crop_id
                    )
                )
                db.execute(delete(CropCycle).where(CropCycle.id == crop_id))
                db.execute(delete(Farm).where(Farm.user_id == owner_id))
                db.execute(delete(User).where(User.id == owner_id))
                db.commit()
