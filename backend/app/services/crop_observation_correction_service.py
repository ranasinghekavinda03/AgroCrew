from dataclasses import dataclass
from uuid import UUID

from sqlalchemy import select
from sqlalchemy.exc import IntegrityError, SQLAlchemyError
from sqlalchemy.orm import Session

from app.db.models.crop_cycle import CropCycle
from app.db.models.crop_observation import CropObservation
from app.db.models.crop_observation_correction import CropObservationCorrection
from app.db.models.farm import Farm
from app.schemas.crop_observation_correction import CropObservationCorrectionCreate


class CropObservationCorrectionServiceError(Exception):
    """A correction operation failed without exposing persistence details."""


class CropObservationCorrectionConflictError(Exception):
    """The expected chain state or idempotency scope conflicts."""


class CropObservationCorrectionPredecessorNotFoundError(Exception):
    """The supplied predecessor is not visible under this base Observation."""


@dataclass(frozen=True)
class CropObservationCorrectionHistory:
    original: CropObservation
    corrections: list[CropObservationCorrection]
    latest: CropObservationCorrection | None


def _owned_crop_query(owner_id: int, crop_cycle_id: int):
    return select(CropCycle).join(Farm).where(
        CropCycle.id == crop_cycle_id,
        CropCycle.farm_id == Farm.id,
        Farm.user_id == owner_id,
    )


def _base_observation_query(crop_cycle_id: int, observation_id: int):
    return select(CropObservation).where(
        CropObservation.id == observation_id,
        CropObservation.crop_cycle_id == crop_cycle_id,
    )


def _latest_query(observation_id: int):
    return (
        select(CropObservationCorrection)
        .where(CropObservationCorrection.observation_id == observation_id)
        .order_by(
            CropObservationCorrection.created_at.desc(),
            CropObservationCorrection.id.desc(),
        )
        .limit(1)
    )


def _matches_request(
    correction: CropObservationCorrection,
    observation_id: int,
    data: CropObservationCorrectionCreate,
) -> bool:
    return (
        correction.observation_id == observation_id
        and correction.supersedes_correction_id == data.supersedes_correction_id
        and correction.observation_date == data.observation_date
        and correction.category == data.category
        and correction.notes == data.notes
        and correction.reason == data.reason
    )


def _correction_by_key(
    db: Session,
    idempotency_key: UUID,
) -> CropObservationCorrection | None:
    return db.scalar(
        select(CropObservationCorrection).where(
            CropObservationCorrection.idempotency_key == idempotency_key
        )
    )


def create_crop_observation_correction(
    db: Session,
    owner_id: int,
    crop_cycle_id: int,
    observation_id: int,
    idempotency_key: UUID,
    data: CropObservationCorrectionCreate,
) -> CropObservationCorrection | None:
    try:
        # A stable lock order prepares this transaction for the later archive
        # check: owned CropCycle, base Observation, then current latest row.
        crop = db.scalar(
            _owned_crop_query(owner_id, crop_cycle_id).with_for_update()
        )
        if crop is None:
            return None

        observation = db.scalar(
            _base_observation_query(crop_cycle_id, observation_id).with_for_update()
        )
        if observation is None:
            return None

        existing = _correction_by_key(db, idempotency_key)
        if existing is not None:
            if _matches_request(existing, observation.id, data):
                return existing
            raise CropObservationCorrectionConflictError

        latest = db.scalar(_latest_query(observation.id).with_for_update())
        predecessor_id = data.supersedes_correction_id
        if predecessor_id is None:
            if latest is not None:
                raise CropObservationCorrectionConflictError
        else:
            predecessor = db.scalar(
                select(CropObservationCorrection).where(
                    CropObservationCorrection.id == predecessor_id,
                    CropObservationCorrection.observation_id == observation.id,
                )
            )
            if predecessor is None:
                raise CropObservationCorrectionPredecessorNotFoundError
            if latest is None or latest.id != predecessor.id:
                raise CropObservationCorrectionConflictError

        correction = CropObservationCorrection(
            observation_id=observation.id,
            idempotency_key=idempotency_key,
            **data.model_dump(),
        )
        db.add(correction)
        db.commit()
        db.refresh(correction)
        return correction
    except (
        CropObservationCorrectionConflictError,
        CropObservationCorrectionPredecessorNotFoundError,
    ):
        db.rollback()
        raise
    except IntegrityError:
        # A concurrent transaction may have committed the same key or won the
        # expected-predecessor race. Resolve only after rolling back the failed
        # transaction; never expose the conflicting row's contents.
        db.rollback()
        try:
            existing = _correction_by_key(db, idempotency_key)
            if existing is not None and _matches_request(
                existing, observation_id, data
            ):
                return existing
        except SQLAlchemyError:
            db.rollback()
            raise CropObservationCorrectionServiceError from None
        raise CropObservationCorrectionConflictError from None
    except SQLAlchemyError:
        db.rollback()
        raise CropObservationCorrectionServiceError from None


def get_crop_observation_correction_history(
    db: Session,
    owner_id: int,
    crop_cycle_id: int,
    observation_id: int,
    *,
    limit: int = 100,
    offset: int = 0,
) -> CropObservationCorrectionHistory | None:
    try:
        if db.scalar(_owned_crop_query(owner_id, crop_cycle_id)) is None:
            return None
        original = db.scalar(
            _base_observation_query(crop_cycle_id, observation_id)
        )
        if original is None:
            return None
        corrections = list(
            db.scalars(
                select(CropObservationCorrection)
                .where(CropObservationCorrection.observation_id == observation_id)
                .order_by(
                    CropObservationCorrection.created_at.asc(),
                    CropObservationCorrection.id.asc(),
                )
                .offset(offset)
                .limit(limit)
            )
        )
        latest = db.scalar(_latest_query(observation_id))
        return CropObservationCorrectionHistory(original, corrections, latest)
    except SQLAlchemyError:
        db.rollback()
        raise CropObservationCorrectionServiceError from None


def get_latest_crop_observation_correction(
    db: Session,
    owner_id: int,
    crop_cycle_id: int,
    observation_id: int,
) -> CropObservationCorrection | None:
    history = get_crop_observation_correction_history(
        db,
        owner_id,
        crop_cycle_id,
        observation_id,
        limit=1,
    )
    return None if history is None else history.latest
