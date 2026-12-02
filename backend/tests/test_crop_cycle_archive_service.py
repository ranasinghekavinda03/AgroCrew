from datetime import date, datetime, timezone
from unittest.mock import MagicMock

import pytest
from sqlalchemy.exc import SQLAlchemyError
from sqlalchemy.orm import Session

from app.db.models import CropCycle
from app.services.crop_cycle_service import (
    CropCycleServiceError,
    CropCycleVersionConflictError,
    set_user_crop_cycle_archive_state,
)


def _crop(*, version: int = 1, archived: bool = False) -> CropCycle:
    return CropCycle(
        id=1,
        farm_id=1,
        crop_type="Rice",
        planting_date=date(2026, 12, 1),
        version=version,
        archived_at=(
            datetime(2026, 12, 2, tzinfo=timezone.utc) if archived else None
        ),
    )


def test_lifecycle_stale_version_rolls_back_without_commit() -> None:
    db = MagicMock(spec=Session)
    crop = _crop(version=2)
    db.scalar.return_value = crop

    with pytest.raises(CropCycleVersionConflictError):
        set_user_crop_cycle_archive_state(
            db,
            owner_id=1,
            crop_id=1,
            expected_version=1,
            archived=True,
        )

    assert crop.archived_at is None
    assert crop.version == 2
    db.rollback.assert_called_once_with()
    db.commit.assert_not_called()


@pytest.mark.parametrize(
    ("archived", "requested_archived"),
    [(False, False), (True, True)],
)
def test_lifecycle_current_version_noop_releases_lock_without_write(
    archived: bool,
    requested_archived: bool,
) -> None:
    db = MagicMock(spec=Session)
    crop = _crop(version=3, archived=archived)
    original_timestamp = crop.archived_at
    db.scalar.return_value = crop

    result = set_user_crop_cycle_archive_state(
        db,
        owner_id=1,
        crop_id=1,
        expected_version=3,
        archived=requested_archived,
    )

    assert result is crop
    assert crop.version == 3
    assert crop.archived_at == original_timestamp
    db.rollback.assert_called_once_with()
    db.commit.assert_not_called()


def test_lifecycle_commit_failure_rolls_back_and_sanitizes() -> None:
    db = MagicMock(spec=Session)
    db.scalar.return_value = _crop()
    db.commit.side_effect = SQLAlchemyError("secret database detail")

    with pytest.raises(CropCycleServiceError) as raised:
        set_user_crop_cycle_archive_state(
            db,
            owner_id=1,
            crop_id=1,
            expected_version=1,
            archived=True,
        )

    assert str(raised.value) == ""
    db.commit.assert_called_once_with()
    db.rollback.assert_called_once_with()
