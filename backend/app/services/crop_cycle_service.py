from sqlalchemy import func, select
from sqlalchemy.exc import IntegrityError, SQLAlchemyError
from sqlalchemy.orm import Session

from app.db.models.crop_cycle import CropCycle
from app.db.models.farm import Farm
from app.schemas.crop_cycle import CropCycleCreate, CropCycleUpdate


class CropCycleServiceError(Exception):
    """A crop operation failed without exposing database details."""


class CropCycleConflictError(CropCycleServiceError):
    """The crop cannot be deleted because dependent data exists."""


class CropCycleArchivedError(CropCycleServiceError):
    """An ordinary update was attempted on an archived crop cycle."""


class CropCycleVersionConflictError(CropCycleServiceError):
    """The supplied lifecycle version is stale."""


def create_crop_cycle(db: Session, owner_id: int, data: CropCycleCreate) -> CropCycle | None:
    try:
        # Locking the parent serializes creation against Farm deletion on PostgreSQL.
        farm = db.scalar(
            select(Farm).where(Farm.id == data.farm_id, Farm.user_id == owner_id).with_for_update()
        )
        if farm is None:
            return None
        crop = CropCycle(**data.model_dump())
        db.add(crop)
        db.commit()
        db.refresh(crop)
        return crop
    except SQLAlchemyError:
        db.rollback()
        raise CropCycleServiceError from None


def list_user_crop_cycles(
    db: Session,
    owner_id: int,
    *,
    limit: int = 100,
    offset: int = 0,
    farm_id: int | None = None,
    archived: bool = False,
) -> list[CropCycle]:
    try:
        archive_filter = (
            CropCycle.archived_at.is_not(None)
            if archived
            else CropCycle.archived_at.is_(None)
        )
        query = (
            select(CropCycle)
            .join(Farm)
            .where(Farm.user_id == owner_id, archive_filter)
        )
        if farm_id is not None:
            query = query.where(Farm.id == farm_id)
        return list(db.scalars(query.order_by(CropCycle.created_at.asc(), CropCycle.id.asc()).offset(offset).limit(limit)))
    except SQLAlchemyError:
        db.rollback()
        raise CropCycleServiceError from None


def _owned_crop_query(owner_id: int, crop_id: int):
    return select(CropCycle).join(Farm).where(
        CropCycle.id == crop_id,
        CropCycle.farm_id == Farm.id,
        Farm.user_id == owner_id,
    )


def get_user_crop_cycle(db: Session, owner_id: int, crop_id: int) -> CropCycle | None:
    try:
        return db.scalar(_owned_crop_query(owner_id, crop_id))
    except SQLAlchemyError:
        db.rollback()
        raise CropCycleServiceError from None


def update_user_crop_cycle(
    db: Session, owner_id: int, crop_id: int, data: CropCycleUpdate
) -> CropCycle | None:
    try:
        crop = db.scalar(_owned_crop_query(owner_id, crop_id).with_for_update())
        if crop is None:
            return None
        if crop.archived_at is not None:
            raise CropCycleArchivedError
        for field, value in data.model_dump().items():
            setattr(crop, field, value)
        crop.version += 1
        db.commit()
        db.refresh(crop)
        return crop
    except CropCycleArchivedError:
        db.rollback()
        raise
    except SQLAlchemyError:
        db.rollback()
        raise CropCycleServiceError from None


def set_user_crop_cycle_archive_state(
    db: Session,
    owner_id: int,
    crop_id: int,
    *,
    expected_version: int,
    archived: bool,
) -> CropCycle | None:
    """Archive or restore under the owned parent lock.

    The lock serializes lifecycle operations with ordinary updates and child
    creation. A matching request that is already in the requested state is a
    true no-op and therefore keeps both its timestamp and version.
    """
    try:
        crop = db.scalar(_owned_crop_query(owner_id, crop_id).with_for_update())
        if crop is None:
            return None
        if crop.version != expected_version:
            raise CropCycleVersionConflictError

        state_changes = (crop.archived_at is None) if archived else (
            crop.archived_at is not None
        )
        if state_changes:
            crop.archived_at = func.now() if archived else None
            crop.version += 1
            db.commit()
            db.refresh(crop)
        else:
            # Close the read transaction and release the row lock without
            # writing an unchanged row.
            db.rollback()
        return crop
    except CropCycleVersionConflictError:
        db.rollback()
        raise
    except SQLAlchemyError:
        db.rollback()
        raise CropCycleServiceError from None


def delete_user_crop_cycle(db: Session, owner_id: int, crop_id: int) -> bool:
    try:
        crop = db.scalar(_owned_crop_query(owner_id, crop_id).with_for_update())
        if crop is None:
            return False
        db.delete(crop)
        db.commit()
        return True
    except IntegrityError:
        db.rollback()
        raise CropCycleConflictError from None
    except SQLAlchemyError:
        db.rollback()
        raise CropCycleServiceError from None
