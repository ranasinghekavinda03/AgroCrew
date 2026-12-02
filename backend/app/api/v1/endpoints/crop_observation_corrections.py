from typing import Annotated
from uuid import UUID

from fastapi import APIRouter, Depends, Header, HTTPException, Path, Query, status
from sqlalchemy.orm import Session

from app.api.dependencies import get_current_user
from app.db.models.user import User
from app.db.session import get_db
from app.schemas.crop_observation import CropObservationResponse
from app.schemas.crop_observation_correction import (
    CropObservationCorrectionCreate,
    CropObservationCorrectionHistoryResponse,
    CropObservationCorrectionResponse,
    CropObservationLatestResponse,
)
from app.services.crop_observation_correction_service import (
    CropObservationCorrectionArchivedError,
    CropObservationCorrectionConflictError,
    CropObservationCorrectionPredecessorNotFoundError,
    CropObservationCorrectionServiceError,
    create_crop_observation_correction,
    get_crop_observation_correction_history,
)


router = APIRouter(
    prefix="/crops/{crop_cycle_id}/observations/{observation_id}/corrections"
)
CropId = Annotated[int, Path(gt=0)]
ObservationId = Annotated[int, Path(gt=0)]
IdempotencyKey = Annotated[UUID, Header(alias="Idempotency-Key")]

ERROR_RESPONSES = {
    401: {"description": "Missing or invalid Bearer access token."},
    404: {"description": "The owned crop, observation, or predecessor was not found."},
    409: {"description": "The correction chain or idempotency key conflicts."},
    422: {"description": "The request data or idempotency key is invalid."},
}


def _not_found() -> HTTPException:
    return HTTPException(status_code=404, detail="Observation not found.")


def _predecessor_not_found() -> HTTPException:
    return HTTPException(status_code=404, detail="Correction predecessor not found.")


def _conflict() -> HTTPException:
    return HTTPException(
        status_code=409,
        detail="Correction conflicts with the current history state.",
    )


def _unavailable() -> HTTPException:
    return HTTPException(
        status_code=500,
        detail="Unable to process the correction operation at this time.",
    )


@router.post(
    "",
    response_model=CropObservationCorrectionResponse,
    status_code=status.HTTP_201_CREATED,
    responses=ERROR_RESPONSES,
    summary="Create an append-only correction for an owned Observation",
)
def create_owned_crop_observation_correction(
    crop_cycle_id: CropId,
    observation_id: ObservationId,
    data: CropObservationCorrectionCreate,
    idempotency_key: IdempotencyKey,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> CropObservationCorrectionResponse:
    try:
        correction = create_crop_observation_correction(
            db,
            current_user.id,
            crop_cycle_id,
            observation_id,
            idempotency_key,
            data,
        )
    except CropObservationCorrectionArchivedError:
        raise HTTPException(
            status_code=409,
            detail="Archived crops must be restored before adding corrections.",
        ) from None
    except CropObservationCorrectionPredecessorNotFoundError:
        raise _predecessor_not_found() from None
    except CropObservationCorrectionConflictError:
        raise _conflict() from None
    except CropObservationCorrectionServiceError:
        raise _unavailable() from None
    if correction is None:
        raise _not_found()
    return CropObservationCorrectionResponse.model_validate(correction)


@router.get(
    "",
    response_model=CropObservationCorrectionHistoryResponse,
    responses=ERROR_RESPONSES,
    summary="Read paginated correction history for an owned Observation",
)
def get_owned_crop_observation_correction_history(
    crop_cycle_id: CropId,
    observation_id: ObservationId,
    limit: Annotated[int, Query(ge=1, le=100)] = 100,
    offset: Annotated[int, Query(ge=0)] = 0,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> CropObservationCorrectionHistoryResponse:
    try:
        history = get_crop_observation_correction_history(
            db,
            current_user.id,
            crop_cycle_id,
            observation_id,
            limit=limit,
            offset=offset,
        )
    except CropObservationCorrectionServiceError:
        raise _unavailable() from None
    if history is None:
        raise _not_found()

    original = history.original
    latest = history.latest
    latest_response = CropObservationLatestResponse(
        source="original" if latest is None else "correction",
        observation_id=original.id,
        correction_id=None if latest is None else latest.id,
        crop_cycle_id=original.crop_cycle_id,
        observation_date=(
            original.observation_date if latest is None else latest.observation_date
        ),
        category=original.category if latest is None else latest.category,
        notes=original.notes if latest is None else latest.notes,
        created_at=original.created_at if latest is None else latest.created_at,
    )
    return CropObservationCorrectionHistoryResponse(
        original=CropObservationResponse.model_validate(original),
        corrections=[
            CropObservationCorrectionResponse.model_validate(item)
            for item in history.corrections
        ],
        latest=latest_response,
        limit=limit,
        offset=offset,
    )
