from datetime import date
from uuid import uuid4

import pytest
from sqlalchemy import inspect, select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session, sessionmaker

from app.db.models import (
    CropCycle,
    CropObservation,
    CropObservationCorrection,
    Farm,
    User,
)


def _seed(db: Session, suffix: str = "") -> tuple[CropObservation, CropObservation]:
    user = User(
        name="Correction Model User",
        email=f"correction-model{suffix}@example.com",
        password_hash="test-hash",
    )
    farm = Farm(name="Correction Model Farm")
    crop = CropCycle(crop_type="Rice", planting_date=date(2026, 11, 1))
    first = CropObservation(
        observation_date=date(2026, 11, 20), category="general", notes="Original one"
    )
    second = CropObservation(
        observation_date=date(2026, 11, 21), category="growth", notes="Original two"
    )
    user.farms.append(farm)
    farm.crop_cycles.append(crop)
    crop.observations.extend([first, second])
    db.add(user)
    db.commit()
    return first, second


def _correction(observation_id: int, predecessor: int | None = None, **overrides):
    values = {
        "observation_id": observation_id,
        "supersedes_correction_id": predecessor,
        "observation_date": date(2026, 11, 22),
        "category": "growth",
        "notes": "Corrected snapshot",
        "reason": "Wrong date",
        "idempotency_key": uuid4(),
        **overrides,
    }
    return CropObservationCorrection(**values)


def test_model_metadata_has_immutable_fields_constraints_and_indexes() -> None:
    table = CropObservationCorrection.__table__
    assert set(table.columns.keys()) == {
        "id", "observation_id", "supersedes_correction_id", "observation_date",
        "category", "notes", "reason", "idempotency_key", "created_at",
    }
    assert "updated_at" not in table.columns
    assert table.c.observation_id.nullable is False
    assert table.c.supersedes_correction_id.nullable is True
    assert table.c.created_at.server_default is not None
    assert {index.name for index in table.indexes} >= {
        "ux_crop_observation_corrections_first",
        "ix_crop_observation_corrections_history",
    }
    assert {constraint.name for constraint in table.constraints} >= {
        "ck_crop_observation_corrections_category_valid",
        "ck_crop_observation_corrections_notes_not_blank",
        "ck_crop_observation_corrections_reason_not_blank",
        "ck_crop_observation_corrections_not_self_referential",
        "fk_correction_predecessor_same_observation",
        "uq_crop_observation_corrections_observation_id_id",
        "uq_crop_observation_corrections_supersedes_correction_id",
    }


def test_model_persists_complete_chain_without_changing_original(
    test_session_factory: sessionmaker[Session],
) -> None:
    with test_session_factory() as db:
        original, _ = _seed(db, "-persist")
        first = _correction(original.id)
        db.add(first)
        db.commit()
        second = _correction(
            original.id,
            first.id,
            observation_date=date(2026, 11, 23),
            notes="Second snapshot 🌱",
            reason="Refined note",
        )
        db.add(second)
        db.commit()
        db.refresh(second)
        assert second.id > first.id
        assert second.created_at is not None
        assert db.get(CropObservation, original.id).notes == "Original one"
        assert [row.id for row in db.scalars(
            select(CropObservationCorrection).order_by(CropObservationCorrection.id)
        )] == [first.id, second.id]


@pytest.mark.parametrize(
    "overrides",
    [
        {"category": "disease"},
        {"notes": "   "},
        {"reason": "   "},
    ],
)
def test_database_checks_reject_invalid_content(
    test_session_factory: sessionmaker[Session], overrides: dict
) -> None:
    with test_session_factory() as db:
        original, _ = _seed(db, f"-{next(iter(overrides))}")
        db.add(_correction(original.id, **overrides))
        with pytest.raises(IntegrityError):
            db.commit()
        db.rollback()


def test_database_allows_only_one_first_and_one_successor(
    test_session_factory: sessionmaker[Session],
) -> None:
    with test_session_factory() as db:
        original, _ = _seed(db, "-linear")
        first = _correction(original.id)
        db.add(first)
        db.commit()
        db.add(_correction(original.id))
        with pytest.raises(IntegrityError):
            db.commit()
        db.rollback()
        db.add(_correction(original.id, first.id))
        db.commit()
        db.add(_correction(original.id, first.id))
        with pytest.raises(IntegrityError):
            db.commit()
        db.rollback()


def test_database_rejects_cross_observation_predecessor_and_self_reference(
    test_session_factory: sessionmaker[Session],
) -> None:
    with test_session_factory() as db:
        first_observation, second_observation = _seed(db, "-same-base")
        predecessor = _correction(first_observation.id)
        db.add(predecessor)
        db.commit()
        db.add(_correction(second_observation.id, predecessor.id))
        with pytest.raises(IntegrityError):
            db.commit()
        db.rollback()
        db.add(_correction(first_observation.id, id=999, predecessor=999))
        with pytest.raises(IntegrityError):
            db.commit()
        db.rollback()


def test_database_restricts_base_and_predecessor_deletion(
    test_session_factory: sessionmaker[Session],
) -> None:
    with test_session_factory() as db:
        original, _ = _seed(db, "-restrict")
        first = _correction(original.id)
        db.add(first)
        db.commit()
        second = _correction(original.id, first.id)
        db.add(second)
        db.commit()
        db.delete(first)
        with pytest.raises(IntegrityError):
            db.commit()
        db.rollback()
        db.delete(original)
        with pytest.raises(IntegrityError):
            db.commit()
        db.rollback()


def test_database_enforces_global_idempotency_key(
    test_session_factory: sessionmaker[Session],
) -> None:
    with test_session_factory() as db:
        first_observation, second_observation = _seed(db, "-key")
        key = uuid4()
        db.add(_correction(first_observation.id, idempotency_key=key))
        db.commit()
        db.add(_correction(second_observation.id, idempotency_key=key))
        with pytest.raises(IntegrityError):
            db.commit()
        db.rollback()
