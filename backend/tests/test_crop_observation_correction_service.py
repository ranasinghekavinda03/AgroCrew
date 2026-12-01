from datetime import date
from unittest.mock import MagicMock
from uuid import uuid4

import pytest
from sqlalchemy.exc import SQLAlchemyError
from sqlalchemy.orm import Session, sessionmaker

from app.db.models import CropCycle, CropObservation, Farm, User
from app.schemas.crop_observation_correction import CropObservationCorrectionCreate
from app.services.crop_observation_correction_service import (
    CropObservationCorrectionConflictError,
    CropObservationCorrectionPredecessorNotFoundError,
    CropObservationCorrectionServiceError,
    create_crop_observation_correction,
    get_crop_observation_correction_history,
    get_latest_crop_observation_correction,
)


def _seed(db: Session, email: str) -> tuple[User, CropCycle, CropObservation]:
    user = User(name="Correction Service User", email=email, password_hash="hash")
    farm = Farm(name="Correction Service Farm")
    crop = CropCycle(crop_type="Rice", planting_date=date(2026, 11, 1))
    observation = CropObservation(
        observation_date=date(2026, 11, 20),
        category="general",
        notes="Original",
    )
    user.farms.append(farm)
    farm.crop_cycles.append(crop)
    crop.observations.append(observation)
    db.add(user)
    db.commit()
    return user, crop, observation


def _data(predecessor: int | None = None, notes: str = "Corrected"):
    return CropObservationCorrectionCreate(
        supersedes_correction_id=predecessor,
        observation_date="2026-11-30",
        category="growth",
        notes=notes,
        reason="Wrong original value",
    )


def test_service_create_replay_chain_history_latest_and_owner_isolation(
    test_session_factory: sessionmaker[Session],
) -> None:
    with test_session_factory() as db:
        owner, crop, observation = _seed(db, "correction-service-owner@example.com")
        other, _, _ = _seed(db, "correction-service-other@example.com")
        key = uuid4()
        first = create_crop_observation_correction(
            db, owner.id, crop.id, observation.id, key, _data()
        )
        assert first is not None
        replay = create_crop_observation_correction(
            db, owner.id, crop.id, observation.id, key, _data()
        )
        assert replay is first
        second = create_crop_observation_correction(
            db,
            owner.id,
            crop.id,
            observation.id,
            uuid4(),
            _data(first.id, "Second"),
        )
        assert second is not None
        history = get_crop_observation_correction_history(
            db, owner.id, crop.id, observation.id
        )
        assert history is not None
        assert history.original.id == observation.id
        assert [item.id for item in history.corrections] == [first.id, second.id]
        assert history.latest is second
        assert get_latest_crop_observation_correction(
            db, owner.id, crop.id, observation.id
        ) is second
        assert get_crop_observation_correction_history(
            db, other.id, crop.id, observation.id
        ) is None
        assert get_latest_crop_observation_correction(
            db, other.id, crop.id, observation.id
        ) is None


def test_service_conflicts_and_hidden_predecessors(
    test_session_factory: sessionmaker[Session],
) -> None:
    with test_session_factory() as db:
        owner, crop, observation = _seed(db, "correction-service-conflict@example.com")
        first = create_crop_observation_correction(
            db, owner.id, crop.id, observation.id, uuid4(), _data()
        )
        assert first is not None
        with pytest.raises(CropObservationCorrectionConflictError):
            create_crop_observation_correction(
                db, owner.id, crop.id, observation.id, uuid4(), _data()
            )
        with pytest.raises(CropObservationCorrectionPredecessorNotFoundError):
            create_crop_observation_correction(
                db, owner.id, crop.id, observation.id, uuid4(), _data(999_999)
            )
        with pytest.raises(CropObservationCorrectionConflictError):
            create_crop_observation_correction(
                db, owner.id, crop.id, observation.id, first.idempotency_key,
                _data(first.id, "Changed replay"),
            )


def test_service_commit_failure_rolls_back_and_sanitizes() -> None:
    db = MagicMock(spec=Session)
    crop = CropCycle(id=1, farm_id=1, crop_type="Rice", planting_date=date(2026, 1, 1))
    observation = CropObservation(
        id=2,
        crop_cycle_id=1,
        observation_date=date(2026, 1, 2),
        category="general",
        notes="Original",
    )
    db.scalar.side_effect = [crop, observation, None, None]
    db.commit.side_effect = SQLAlchemyError("secret SQL detail")
    with pytest.raises(CropObservationCorrectionServiceError) as raised:
        create_crop_observation_correction(
            db, 1, 1, 2, uuid4(), _data()
        )
    assert str(raised.value) == ""
    db.rollback.assert_called_once_with()


def test_history_database_failure_rolls_back_and_sanitizes() -> None:
    db = MagicMock(spec=Session)
    db.scalar.side_effect = SQLAlchemyError("secret SQL detail")
    with pytest.raises(CropObservationCorrectionServiceError) as raised:
        get_crop_observation_correction_history(db, 1, 1, 1)
    assert str(raised.value) == ""
    db.rollback.assert_called_once_with()
