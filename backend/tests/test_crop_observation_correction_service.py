from datetime import date, datetime, timezone
from unittest.mock import MagicMock
from uuid import uuid4

import pytest
from sqlalchemy import inspect
from sqlalchemy.exc import SQLAlchemyError
from sqlalchemy.orm import Session, sessionmaker

from app.db.models import CropCycle, CropObservation, Farm, User
from app.schemas.crop_observation_correction import CropObservationCorrectionCreate
from app.services.crop_observation_correction_service import (
    CropObservationCorrectionChainIntegrityError,
    CropObservationCorrectionConflictError,
    CropObservationCorrectionPredecessorNotFoundError,
    CropObservationCorrectionServiceError,
    create_crop_observation_correction,
    get_crop_observation_correction_history,
    get_latest_crop_observation_correction,
    _resolve_chain_tail,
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


def test_latest_and_history_follow_chain_when_timestamps_are_reversed(
    test_session_factory: sessionmaker[Session],
) -> None:
    with test_session_factory() as db:
        owner, crop, observation = _seed(
            db, "correction-service-reversed-time@example.com"
        )
        first = create_crop_observation_correction(
            db, owner.id, crop.id, observation.id, uuid4(), _data()
        )
        assert first is not None
        second = create_crop_observation_correction(
            db,
            owner.id,
            crop.id,
            observation.id,
            uuid4(),
            _data(first.id, "Logical tail"),
        )
        assert second is not None

        first.created_at = datetime(2026, 12, 2, tzinfo=timezone.utc)
        second.created_at = datetime(2026, 12, 1, tzinfo=timezone.utc)
        db.commit()
        db.expire_all()

        history = get_crop_observation_correction_history(
            db, owner.id, crop.id, observation.id
        )
        assert history is not None
        assert history.latest is second
        assert [item.id for item in history.corrections] == [first.id, second.id]
        assert history.original.notes == "Original"

        third = create_crop_observation_correction(
            db,
            owner.id,
            crop.id,
            observation.id,
            uuid4(),
            _data(second.id, "New actual tail"),
        )
        assert third is not None
        assert get_latest_crop_observation_correction(
            db, owner.id, crop.id, observation.id
        ) is third
        with pytest.raises(CropObservationCorrectionConflictError):
            create_crop_observation_correction(
                db,
                owner.id,
                crop.id,
                observation.id,
                uuid4(),
                _data(first.id, "Stale branch"),
            )
        assert db.get(CropObservation, observation.id).notes == "Original"


def test_equal_timestamps_and_independent_observations_keep_chain_order(
    test_session_factory: sessionmaker[Session],
) -> None:
    with test_session_factory() as db:
        owner, crop, first_observation = _seed(
            db, "correction-service-equal-time@example.com"
        )
        second_observation = CropObservation(
            crop_cycle_id=crop.id,
            observation_date=date(2026, 11, 21),
            category="soil",
            notes="Independent original",
        )
        db.add(second_observation)
        db.commit()

        chain = []
        predecessor = None
        for index in range(3):
            correction = create_crop_observation_correction(
                db,
                owner.id,
                crop.id,
                first_observation.id,
                uuid4(),
                _data(predecessor, f"Version {index}"),
            )
            assert correction is not None
            chain.append(correction)
            predecessor = correction.id
        independent = create_crop_observation_correction(
            db,
            owner.id,
            crop.id,
            second_observation.id,
            uuid4(),
            _data(None, "Independent correction"),
        )
        assert independent is not None

        tied = datetime(2026, 12, 1, tzinfo=timezone.utc)
        for correction in chain:
            correction.created_at = tied
        independent.created_at = tied
        db.commit()
        db.expire_all()

        first_history = get_crop_observation_correction_history(
            db, owner.id, crop.id, first_observation.id, limit=2, offset=1
        )
        assert first_history is not None
        assert [item.id for item in first_history.corrections] == [
            chain[1].id,
            chain[2].id,
        ]
        assert first_history.latest.id == chain[2].id
        second_history = get_crop_observation_correction_history(
            db, owner.id, crop.id, second_observation.id
        )
        assert second_history is not None
        assert [item.id for item in second_history.corrections] == [independent.id]
        assert second_history.latest.id == independent.id


def test_chain_tail_resolution_fails_safely_for_multiple_tails() -> None:
    db = MagicMock(spec=Session)
    db.scalars.return_value = [
        MagicMock(spec=CropObservation),
        MagicMock(spec=CropObservation),
    ]
    with pytest.raises(CropObservationCorrectionChainIntegrityError):
        _resolve_chain_tail(db, 1)


def test_create_early_returns_close_read_transactions_and_detach_replay(
    test_session_factory: sessionmaker[Session],
) -> None:
    with test_session_factory() as db:
        owner, crop, observation = _seed(
            db, "correction-service-early-return@example.com"
        )
        assert create_crop_observation_correction(
            db, owner.id, 999_999, observation.id, uuid4(), _data()
        ) is None
        assert db.in_transaction() is False
        assert create_crop_observation_correction(
            db, owner.id, crop.id, 999_999, uuid4(), _data()
        ) is None
        assert db.in_transaction() is False

        key = uuid4()
        created = create_crop_observation_correction(
            db, owner.id, crop.id, observation.id, key, _data()
        )
        assert created is not None
        replay = create_crop_observation_correction(
            db, owner.id, crop.id, observation.id, key, _data()
        )
        assert replay is created
        assert inspect(replay).detached
        assert db.in_transaction() is False
        assert replay.notes == "Corrected"
        assert replay.reason == "Wrong original value"
        history = get_crop_observation_correction_history(
            db, owner.id, crop.id, observation.id
        )
        assert history is not None
        assert len(history.corrections) == 1
        assert history.latest.id == replay.id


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
