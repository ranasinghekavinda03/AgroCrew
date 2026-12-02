from dataclasses import dataclass
from uuid import UUID

from sqlalchemy import exists, literal, select
from sqlalchemy.exc import IntegrityError, SQLAlchemyError
from sqlalchemy.orm import Session, aliased, object_session

from app.db.models.crop_cycle import CropCycle
from app.db.models.crop_observation import CropObservation
from app.db.models.crop_observation_correction import CropObservationCorrection
from app.db.models.farm import Farm
from app.schemas.crop_observation_correction import CropObservationCorrectionCreate


class CropObservationCorrectionServiceError(Exception):
    """A correction operation failed without exposing persistence details."""


class CropObservationCorrectionConflictError(Exception):
    """The expected chain state or idempotency scope conflicts."""


class CropObservationCorrectionArchivedError(
    CropObservationCorrectionConflictError
):
    """A new correction was attempted on an archived crop cycle."""


class CropObservationCorrectionPredecessorNotFoundError(Exception):
    """The supplied predecessor is not visible under this base Observation."""


class CropObservationCorrectionChainIntegrityError(
    CropObservationCorrectionServiceError
):
    """Persisted correction rows do not form one valid linear chain."""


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


def _chain_tail_query(observation_id: int):
    successor = aliased(CropObservationCorrection)
    return select(CropObservationCorrection).where(
        CropObservationCorrection.observation_id == observation_id,
        ~exists(
            select(1).where(
                successor.observation_id == observation_id,
                successor.supersedes_correction_id
                == CropObservationCorrection.id,
            )
        ),
    )


def _resolve_chain_tail(
    db: Session,
    observation_id: int,
    *,
    for_update: bool = False,
) -> CropObservationCorrection | None:
    query = _chain_tail_query(observation_id).order_by(
        CropObservationCorrection.id.asc()
    ).limit(2)
    if for_update:
        query = query.with_for_update()
    tails = list(db.scalars(query))
    if len(tails) > 1:
        raise CropObservationCorrectionChainIntegrityError
    if tails:
        return tails[0]
    if db.scalar(
        select(
            exists().where(
                CropObservationCorrection.observation_id == observation_id
            )
        )
    ):
        raise CropObservationCorrectionChainIntegrityError
    return None


def _history_query(observation_id: int):
    chain = (
        select(
            CropObservationCorrection.id.label("correction_id"),
            literal(0).label("chain_position"),
        )
        .where(
            CropObservationCorrection.observation_id == observation_id,
            CropObservationCorrection.supersedes_correction_id.is_(None),
        )
        .cte("correction_chain", recursive=True)
    )
    successor = aliased(CropObservationCorrection)
    chain = chain.union_all(
        select(
            successor.id,
            chain.c.chain_position + 1,
        ).where(
            successor.observation_id == observation_id,
            successor.supersedes_correction_id == chain.c.correction_id,
        )
    )
    return (
        select(CropObservationCorrection)
        .join(chain, CropObservationCorrection.id == chain.c.correction_id)
        .order_by(chain.c.chain_position.asc())
    )


def _release_read_transaction(
    db: Session,
    value: CropObservationCorrection | None = None,
) -> CropObservationCorrection | None:
    # Detach a replay before rollback so its already-loaded response fields are
    # not expired. Rollback then closes the read transaction and releases any
    # parent/base row locks acquired by this service call.
    if value is not None and object_session(value) is db:
        db.expunge(value)
    db.rollback()
    return value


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
            _release_read_transaction(db)
            return None

        observation = db.scalar(
            _base_observation_query(crop_cycle_id, observation_id).with_for_update()
        )
        if observation is None:
            _release_read_transaction(db)
            return None

        existing = _correction_by_key(db, idempotency_key)
        if existing is not None:
            if _matches_request(existing, observation.id, data):
                return _release_read_transaction(db, existing)
            raise CropObservationCorrectionConflictError

        if crop.archived_at is not None:
            raise CropObservationCorrectionArchivedError

        latest = _resolve_chain_tail(db, observation.id, for_update=True)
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
                return _release_read_transaction(db, existing)
        except SQLAlchemyError:
            db.rollback()
            raise CropObservationCorrectionServiceError from None
        raise CropObservationCorrectionConflictError from None
    except CropObservationCorrectionServiceError:
        db.rollback()
        raise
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
                _history_query(observation_id)
                .offset(offset)
                .limit(limit)
            )
        )
        latest = _resolve_chain_tail(db, observation_id)
        return CropObservationCorrectionHistory(original, corrections, latest)
    except CropObservationCorrectionServiceError:
        db.rollback()
        raise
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
