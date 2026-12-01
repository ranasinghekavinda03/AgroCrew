# AgroCrew Step 29B1 — Observation Correction Backend Review Evidence

Date: 2026-12-01
Verdict: **PASS WITH WARNINGS**

## 1. Initial Git state

Initial HEAD was `cd90ae1faeb8f42d06d8fcd889d32d25a471a758`.

Before implementation, tracked modifications were the pre-existing `README.md` and `docs/AGROCREW_PROJECT_HANDOVER.md`. Untracked files were six preserved Step 28 evidence documents plus the Step 29A design and evidence documents. Initial `git diff --check` exited 0 with only pre-existing LF→CRLF warnings. Initial `git diff --stat` reported only the two pre-existing tracked documentation changes: 367 insertions and 260 deletions.

No pre-existing tracked/untracked work was deleted, restored, staged, committed, or pushed.

## 2. Approved decisions and scope

Execution of the Step 29B1 prompt approved D1, D2, D3, D10, and D11: separate append-only correction resources, required 2,000-code-point reason, future latest-only presentation direction, one linear chain with stale 409, and persistent client-generated UUID idempotency.

Implemented scope is backend correction persistence, validation, service, additive routes, migration, tests, and documentation. Archive/restore, existing Observation overlays, Flutter correction work, and erasure were not implemented.

## 3. Source-grounded architecture findings

The existing system uses SQLAlchemy 2 mapped models, Pydantic v2, synchronous Sessions, service-managed commit/rollback, FastAPI Bearer authentication, owner-scoped joins, nested Observation routes, SQLite isolated fixtures with PostgreSQL opt-in modules, and Alembic head `7c4f1e8a9b2d` before this step.

Existing Observation POST/list/detail contracts and restrictive CropCycle deletion were preserved.

## 4. Complete new and modified backend source

The blocks between the markers contain the complete working-tree backend source and tests changed by Step 29B1. Documentation/evidence are excluded from recursive self-embedding.

<!-- BEGIN EMBEDDED BACKEND FILES -->
#### `backend/app/db/models/crop_observation_correction.py`

```python
from datetime import date, datetime
from typing import TYPE_CHECKING
from uuid import UUID

from sqlalchemy import (
    CheckConstraint,
    Date,
    DateTime,
    ForeignKey,
    ForeignKeyConstraint,
    Index,
    Integer,
    String,
    Text,
    UniqueConstraint,
    Uuid,
    func,
    text,
)
from sqlalchemy.orm import Mapped, mapped_column, relationship

from app.db.base import Base
if TYPE_CHECKING:
    from app.db.models.crop_observation import CropObservation


class CropObservationCorrection(Base):
    __tablename__ = "crop_observation_corrections"
    __table_args__ = (
        CheckConstraint(
            "category IN ('general', 'growth', 'irrigation', "
            "'pest_or_disease_symptom', 'soil', 'other')",
            name="category_valid",
        ),
        CheckConstraint("length(trim(notes)) > 0", name="notes_not_blank"),
        CheckConstraint("length(trim(reason)) > 0", name="reason_not_blank"),
        CheckConstraint(
            "supersedes_correction_id IS NULL OR supersedes_correction_id <> id",
            name="not_self_referential",
        ),
        UniqueConstraint(
            "observation_id",
            "id",
            name="uq_crop_observation_corrections_observation_id_id",
        ),
        UniqueConstraint(
            "supersedes_correction_id",
            name="uq_crop_observation_corrections_supersedes_correction_id",
        ),
        ForeignKeyConstraint(
            ["observation_id", "supersedes_correction_id"],
            [
                "crop_observation_corrections.observation_id",
                "crop_observation_corrections.id",
            ],
            name="fk_correction_predecessor_same_observation",
            ondelete="RESTRICT",
        ),
        Index(
            "ux_crop_observation_corrections_first",
            "observation_id",
            unique=True,
            sqlite_where=text("supersedes_correction_id IS NULL"),
            postgresql_where=text("supersedes_correction_id IS NULL"),
        ),
        Index(
            "ix_crop_observation_corrections_history",
            "observation_id",
            "created_at",
            "id",
        ),
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    observation_id: Mapped[int] = mapped_column(
        ForeignKey("crop_observations.id", ondelete="RESTRICT"),
        nullable=False,
    )
    supersedes_correction_id: Mapped[int | None] = mapped_column(
        Integer,
        nullable=True,
    )
    observation_date: Mapped[date] = mapped_column(Date, nullable=False)
    category: Mapped[str] = mapped_column(String(32), nullable=False)
    notes: Mapped[str] = mapped_column(Text, nullable=False)
    reason: Mapped[str] = mapped_column(Text, nullable=False)
    idempotency_key: Mapped[UUID] = mapped_column(
        Uuid(as_uuid=True),
        nullable=False,
        unique=True,
    )
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True),
        nullable=False,
        server_default=func.now(),
    )

    observation: Mapped["CropObservation"] = relationship(
        back_populates="corrections",
    )
```

#### `backend/app/db/models/crop_observation.py`

```python
from datetime import date, datetime
from typing import TYPE_CHECKING

from sqlalchemy import CheckConstraint, Date, DateTime, ForeignKey, Index, Integer, String, Text, func
from sqlalchemy.orm import Mapped, mapped_column, relationship

from app.db.base import Base

if TYPE_CHECKING:
    from app.db.models.crop_cycle import CropCycle
    from app.db.models.crop_observation_correction import CropObservationCorrection


CROP_OBSERVATION_CATEGORIES = (
    "general",
    "growth",
    "irrigation",
    "pest_or_disease_symptom",
    "soil",
    "other",
)


class CropObservation(Base):
    __tablename__ = "crop_observations"
    __table_args__ = (
        CheckConstraint(
            "category IN ('general', 'growth', 'irrigation', "
            "'pest_or_disease_symptom', 'soil', 'other')",
            name="category_valid",
        ),
        CheckConstraint(
            "length(trim(notes)) > 0",
            name="notes_not_blank",
        ),
        # PostgreSQL can scan this ascending index backward for the API's
        # all-descending timeline order; plain columns remain SQLite-friendly.
        Index(
            "ix_crop_observations_timeline",
            "crop_cycle_id",
            "observation_date",
            "created_at",
            "id",
        ),
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    crop_cycle_id: Mapped[int] = mapped_column(
        ForeignKey("crop_cycles.id", ondelete="RESTRICT"),
        nullable=False,
    )
    observation_date: Mapped[date] = mapped_column(Date, nullable=False)
    category: Mapped[str] = mapped_column(String(32), nullable=False)
    notes: Mapped[str] = mapped_column(Text, nullable=False)
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True),
        nullable=False,
        server_default=func.now(),
    )
    updated_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True),
        nullable=False,
        server_default=func.now(),
        onupdate=func.now(),
    )

    crop_cycle: Mapped["CropCycle"] = relationship(back_populates="observations")
    corrections: Mapped[list["CropObservationCorrection"]] = relationship(
        back_populates="observation",
        passive_deletes="all",
    )
```

#### `backend/app/db/models/__init__.py`

```python
from app.db.models.crop_cycle import CropCycle
from app.db.models.crop_observation import CropObservation
from app.db.models.crop_observation_correction import CropObservationCorrection
from app.db.models.farm import Farm
from app.db.models.refresh_token import RefreshToken
from app.db.models.user import User

__all__ = [
    "CropCycle",
    "CropObservation",
    "CropObservationCorrection",
    "Farm",
    "RefreshToken",
    "User",
]
```

#### `backend/app/schemas/crop_observation_correction.py`

```python
import re
from datetime import date, datetime
from typing import Literal

from pydantic import BaseModel, ConfigDict, Field, StrictInt, field_validator

from app.schemas.crop_observation import (
    CropObservationCategory,
    CropObservationResponse,
    NOTES_MAX_LENGTH,
)


REASON_MAX_LENGTH = 2_000


class CropObservationCorrectionCreate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    supersedes_correction_id: StrictInt | None
    observation_date: date
    category: CropObservationCategory
    notes: str = Field(min_length=1, max_length=NOTES_MAX_LENGTH)
    reason: str = Field(min_length=1, max_length=REASON_MAX_LENGTH)

    @field_validator("supersedes_correction_id")
    @classmethod
    def predecessor_must_be_positive(cls, value: int | None) -> int | None:
        if value is not None and value <= 0:
            raise ValueError("Correction predecessor ID must be positive.")
        return value

    @field_validator("observation_date", mode="before")
    @classmethod
    def accept_ascii_calendar_date_only(cls, value):
        if isinstance(value, date) and not isinstance(value, datetime):
            return value
        if not isinstance(value, str) or re.fullmatch(
            r"[0-9]{4}-[0-9]{2}-[0-9]{2}", value
        ) is None:
            raise ValueError("Date must use the YYYY-MM-DD format.")
        try:
            return date.fromisoformat(value)
        except ValueError:
            raise ValueError("Date must use the YYYY-MM-DD format.") from None

    @field_validator("notes", "reason", mode="before")
    @classmethod
    def normalize_required_text(cls, value):
        if isinstance(value, str):
            return value.strip()
        return value


class CropObservationCorrectionResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: int
    observation_id: int
    supersedes_correction_id: int | None
    observation_date: date
    category: CropObservationCategory
    notes: str
    reason: str
    created_at: datetime


class CropObservationLatestResponse(BaseModel):
    source: Literal["original", "correction"]
    observation_id: int
    correction_id: int | None
    crop_cycle_id: int
    observation_date: date
    category: CropObservationCategory
    notes: str
    created_at: datetime


class CropObservationCorrectionHistoryResponse(BaseModel):
    original: CropObservationResponse
    corrections: list[CropObservationCorrectionResponse]
    latest: CropObservationLatestResponse
    limit: int
    offset: int
```

#### `backend/app/services/crop_observation_correction_service.py`

```python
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
```

#### `backend/app/api/v1/endpoints/crop_observation_corrections.py`

```python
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
```

#### `backend/app/api/v1/router.py`

```python
from fastapi import APIRouter

from app.api.v1.endpoints import (
    auth,
    crop_observation_corrections,
    crop_observations,
    crops,
    farms,
    health,
)

api_router = APIRouter()

api_router.include_router(
    auth.router,
    tags=["Authentication"],
)

api_router.include_router(
    farms.router,
    tags=["Farms"],
)

api_router.include_router(
    crops.router,
    tags=["Crops"],
)

api_router.include_router(
    crop_observations.router,
    tags=["Crop Observations"],
)

api_router.include_router(
    crop_observation_corrections.router,
    tags=["Crop Observation Corrections"],
)

api_router.include_router(
    health.router,
    tags=["Health"],
)
```

#### `backend/app/main.py`

```python
from fastapi import FastAPI, Request, status
from fastapi.encoders import jsonable_encoder
from fastapi.exceptions import RequestValidationError
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse

from app.api.v1.router import api_router
from app.core.config import settings

app = FastAPI(
    title="AgroCrew API",
    description="Backend API for the AgroCrew Smart Farming Assistant",
    version="0.1.0",
)

app.add_middleware(
    CORSMiddleware,
    allow_origins=settings.cors_allowed_origins,
    allow_credentials=False,
    allow_methods=["GET", "POST", "PUT", "DELETE"],
    allow_headers=["Content-Type", "Authorization", "Idempotency-Key"],
)

app.include_router(
    api_router,
    prefix="/api/v1",
)


@app.exception_handler(RequestValidationError)
async def sanitized_validation_error(
    _request: Request,
    exc: RequestValidationError,
) -> JSONResponse:
    errors = [
        {key: value for key, value in error.items() if key != "input"}
        for error in exc.errors()
    ]
    return JSONResponse(
        status_code=status.HTTP_422_UNPROCESSABLE_CONTENT,
        content=jsonable_encoder({"detail": errors}),
    )


@app.get("/")
async def root():
    return {
        "name": "AgroCrew API",
        "status": "running",
    }
```

#### `backend/alembic/versions/91d6c2f47a10_create_crop_observation_corrections.py`

```python
"""create_crop_observation_corrections

Revision ID: 91d6c2f47a10
Revises: 7c4f1e8a9b2d
Create Date: 2026-12-01 00:00:00.000000

"""
from typing import Sequence, Union

from alembic import op
import sqlalchemy as sa


revision: str = "91d6c2f47a10"
down_revision: Union[str, Sequence[str], None] = "7c4f1e8a9b2d"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    """Create immutable, append-only Observation correction history."""
    op.create_table(
        "crop_observation_corrections",
        sa.Column("id", sa.Integer(), nullable=False),
        sa.Column("observation_id", sa.Integer(), nullable=False),
        sa.Column("supersedes_correction_id", sa.Integer(), nullable=True),
        sa.Column("observation_date", sa.Date(), nullable=False),
        sa.Column("category", sa.String(length=32), nullable=False),
        sa.Column("notes", sa.Text(), nullable=False),
        sa.Column("reason", sa.Text(), nullable=False),
        sa.Column("idempotency_key", sa.Uuid(), nullable=False),
        sa.Column(
            "created_at",
            sa.DateTime(timezone=True),
            server_default=sa.text("now()"),
            nullable=False,
        ),
        sa.CheckConstraint(
            "category IN ('general', 'growth', 'irrigation', "
            "'pest_or_disease_symptom', 'soil', 'other')",
            name=op.f("ck_crop_observation_corrections_category_valid"),
        ),
        sa.CheckConstraint(
            "length(trim(notes)) > 0",
            name=op.f("ck_crop_observation_corrections_notes_not_blank"),
        ),
        sa.CheckConstraint(
            "length(trim(reason)) > 0",
            name=op.f("ck_crop_observation_corrections_reason_not_blank"),
        ),
        sa.CheckConstraint(
            "supersedes_correction_id IS NULL OR supersedes_correction_id <> id",
            name=op.f("ck_crop_observation_corrections_not_self_referential"),
        ),
        sa.ForeignKeyConstraint(
            ["observation_id"],
            ["crop_observations.id"],
            name=op.f(
                "fk_crop_observation_corrections_observation_id_crop_observations"
            ),
            ondelete="RESTRICT",
        ),
        sa.ForeignKeyConstraint(
            ["observation_id", "supersedes_correction_id"],
            [
                "crop_observation_corrections.observation_id",
                "crop_observation_corrections.id",
            ],
            name="fk_correction_predecessor_same_observation",
            ondelete="RESTRICT",
        ),
        sa.PrimaryKeyConstraint(
            "id", name=op.f("pk_crop_observation_corrections")
        ),
        sa.UniqueConstraint(
            "idempotency_key",
            name=op.f("uq_crop_observation_corrections_idempotency_key"),
        ),
        sa.UniqueConstraint(
            "observation_id",
            "id",
            name="uq_crop_observation_corrections_observation_id_id",
        ),
        sa.UniqueConstraint(
            "supersedes_correction_id",
            name="uq_crop_observation_corrections_supersedes_correction_id",
        ),
    )
    op.create_index(
        "ux_crop_observation_corrections_first",
        "crop_observation_corrections",
        ["observation_id"],
        unique=True,
        postgresql_where=sa.text("supersedes_correction_id IS NULL"),
        sqlite_where=sa.text("supersedes_correction_id IS NULL"),
    )
    op.create_index(
        "ix_crop_observation_corrections_history",
        "crop_observation_corrections",
        ["observation_id", "created_at", "id"],
        unique=False,
    )


def downgrade() -> None:
    """Drop correction history; export retained data before any real downgrade."""
    op.drop_index(
        "ix_crop_observation_corrections_history",
        table_name="crop_observation_corrections",
    )
    op.drop_index(
        "ux_crop_observation_corrections_first",
        table_name="crop_observation_corrections",
    )
    op.drop_table("crop_observation_corrections")
```

#### `backend/tests/conftest.py`

```python
from collections.abc import Generator
import os

os.environ["JWT_SECRET_KEY"] = "tests-only-jwt-secret-that-is-at-least-32-bytes-long"
os.environ["JWT_ALGORITHM"] = "HS256"
os.environ["ACCESS_TOKEN_EXPIRE_MINUTES"] = "30"
os.environ["REFRESH_TOKEN_EXPIRE_DAYS"] = "7"

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine, event
from sqlalchemy.orm import Session, sessionmaker
from sqlalchemy.pool import StaticPool

from app.db.base import Base
from app.db.session import get_db
from app.main import app


@pytest.fixture
def test_session_factory() -> Generator[sessionmaker[Session], None, None]:
    engine = create_engine(
        "sqlite+pysqlite:///:memory:",
        connect_args={"check_same_thread": False},
        poolclass=StaticPool,
    )

    @event.listens_for(engine, "connect")
    def enable_sqlite_foreign_keys(dbapi_connection, _connection_record) -> None:
        cursor = dbapi_connection.cursor()
        cursor.execute("PRAGMA foreign_keys=ON")
        cursor.close()

    Base.metadata.create_all(engine)
    factory = sessionmaker(bind=engine, autoflush=False, expire_on_commit=False)

    yield factory

    # SQLite cannot drop a populated self-referencing table while FK checks
    # remain enabled. Runtime operations above keep them enabled; only the
    # disposable fixture schema teardown disables checks.
    with engine.begin() as connection:
        connection.exec_driver_sql("PRAGMA foreign_keys=OFF")
        Base.metadata.drop_all(connection)
        connection.exec_driver_sql("PRAGMA foreign_keys=ON")
    engine.dispose()


@pytest.fixture
def client(
    test_session_factory: sessionmaker[Session],
) -> Generator[TestClient, None, None]:
    def override_get_db() -> Generator[Session, None, None]:
        with test_session_factory() as session:
            yield session

    app.dependency_overrides[get_db] = override_get_db
    with TestClient(app) as test_client:
        yield test_client
    app.dependency_overrides.clear()
```

#### `backend/tests/test_crop_observation_correction_schema.py`

```python
from datetime import date

import pytest
from pydantic import ValidationError

from app.schemas.crop_observation_correction import CropObservationCorrectionCreate


VALID = {
    "supersedes_correction_id": None,
    "observation_date": "2026-11-30",
    "category": "growth",
    "notes": "  Corrected farmer observation.  ",
    "reason": "  I selected the wrong date.  ",
}


@pytest.mark.parametrize(
    "category",
    ["general", "growth", "irrigation", "pest_or_disease_symptom", "soil", "other"],
)
def test_correction_schema_accepts_categories_and_normalizes_text(category: str) -> None:
    value = CropObservationCorrectionCreate(**{**VALID, "category": category})
    assert value.category == category
    assert value.notes == "Corrected farmer observation."
    assert value.reason == "I selected the wrong date."
    assert value.supersedes_correction_id is None


def test_correction_schema_accepts_positive_predecessor() -> None:
    value = CropObservationCorrectionCreate(
        **{**VALID, "supersedes_correction_id": 7}
    )
    assert value.supersedes_correction_id == 7


@pytest.mark.parametrize("value", [0, -1, 1.0, "1", True])
def test_correction_schema_rejects_invalid_predecessor(value: object) -> None:
    with pytest.raises(ValidationError):
        CropObservationCorrectionCreate(
            **{**VALID, "supersedes_correction_id": value}
        )


@pytest.mark.parametrize("field,limit", [("notes", 10_000), ("reason", 2_000)])
def test_correction_schema_text_boundaries(field: str, limit: int) -> None:
    accepted = CropObservationCorrectionCreate(
        **{**VALID, field: "🌱" * limit}
    )
    assert len(getattr(accepted, field)) == limit
    with pytest.raises(ValidationError):
        CropObservationCorrectionCreate(
            **{**VALID, field: f"  {'🌱' * (limit + 1)}  "}
        )


@pytest.mark.parametrize("field", ["notes", "reason"])
@pytest.mark.parametrize("value", [None, "", "   ", "\t\r\n"])
def test_correction_schema_rejects_missing_or_blank_text(
    field: str, value: object
) -> None:
    payload = {**VALID}
    if value is None:
        payload.pop(field)
    else:
        payload[field] = value
    with pytest.raises(ValidationError):
        CropObservationCorrectionCreate(**payload)


@pytest.mark.parametrize(
    "raw",
    [
        "2026-W48-5", "20261130", "2026-334", "2026-1-01", "2026-11-3",
        "2026-02-30", "2026-11-30T00:00:00", "２０２６-１１-３０",
        "٢٠٢٦-١١-٣٠", 20261130,
    ],
)
def test_correction_schema_rejects_non_exact_calendar_dates(raw: object) -> None:
    with pytest.raises(ValidationError):
        CropObservationCorrectionCreate(**{**VALID, "observation_date": raw})


@pytest.mark.parametrize(
    "raw,expected",
    [("2024-02-29", date(2024, 2, 29)), ("2099-12-31", date(2099, 12, 31))],
)
def test_correction_schema_accepts_leap_and_future_dates(raw: str, expected: date) -> None:
    assert CropObservationCorrectionCreate(
        **{**VALID, "observation_date": raw}
    ).observation_date == expected


@pytest.mark.parametrize(
    "field",
    ["id", "observation_id", "crop_cycle_id", "user_id", "created_at", "idempotency_key"],
)
def test_correction_schema_forbids_server_fields(field: str) -> None:
    with pytest.raises(ValidationError):
        CropObservationCorrectionCreate(**{**VALID, field: 1})


def test_correction_schema_requires_explicit_predecessor_key() -> None:
    payload = {**VALID}
    payload.pop("supersedes_correction_id")
    with pytest.raises(ValidationError):
        CropObservationCorrectionCreate(**payload)
```

#### `backend/tests/test_crop_observation_correction_model.py`

```python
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
```

#### `backend/tests/test_crop_observation_correction_service.py`

```python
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
```

#### `backend/tests/test_crop_observation_correction_api.py`

```python
from uuid import UUID, uuid4

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import func, select
from sqlalchemy.orm import Session, sessionmaker

from app.db.models import CropObservation, CropObservationCorrection
from app.services.crop_observation_correction_service import (
    CropObservationCorrectionServiceError,
)


PASSWORD = "StrongTestPassword123!"


def _login(client: TestClient, email: str) -> str:
    assert client.post(
        "/api/v1/auth/register",
        json={"name": "Correction Farmer", "email": email, "password": PASSWORD},
    ).status_code == 201
    response = client.post(
        "/api/v1/auth/login", json={"email": email, "password": PASSWORD}
    )
    assert response.status_code == 200
    return response.json()["access_token"]


def _headers(token: str, key: UUID | str | None = None) -> dict[str, str]:
    headers = {"Authorization": f"Bearer {token}"}
    if key is not None:
        headers["Idempotency-Key"] = str(key)
    return headers


def _graph(client: TestClient, token: str, suffix: str = "") -> tuple[dict, dict]:
    farm = client.post(
        "/api/v1/farms",
        headers=_headers(token),
        json={"name": f"Correction Farm {suffix}"},
    ).json()
    crop = client.post(
        "/api/v1/crops",
        headers=_headers(token),
        json={
            "farm_id": farm["id"],
            "crop_type": "Tomato",
            "planting_date": "2026-11-01",
        },
    ).json()
    observation = client.post(
        f"/api/v1/crops/{crop['id']}/observations",
        headers=_headers(token),
        json={
            "observation_date": "2026-11-20",
            "category": "general",
            "notes": "Original farmer note",
        },
    ).json()
    return crop, observation


def _payload(predecessor: int | None = None, **overrides) -> dict:
    return {
        "supersedes_correction_id": predecessor,
        "observation_date": "2026-11-30",
        "category": "growth",
        "notes": "  Corrected farmer observation.  ",
        "reason": "  I selected the wrong date.  ",
        **overrides,
    }


def _url(crop: dict, observation: dict) -> str:
    return (
        f"/api/v1/crops/{crop['id']}/observations/"
        f"{observation['id']}/corrections"
    )


def test_create_chain_history_idempotency_and_backward_compatibility(
    client: TestClient,
    test_session_factory: sessionmaker[Session],
) -> None:
    token = _login(client, "correction-contract@example.com")
    crop, original = _graph(client, token)
    base_url = _url(crop, original)
    first_key = uuid4()
    first = client.post(
        base_url,
        headers=_headers(token, first_key),
        json=_payload(),
    )
    assert first.status_code == 201
    first_body = first.json()
    assert set(first_body) == {
        "id", "observation_id", "supersedes_correction_id", "observation_date",
        "category", "notes", "reason", "created_at",
    }
    assert "idempotency_key" not in first.text
    assert first_body["observation_id"] == original["id"]
    assert first_body["supersedes_correction_id"] is None
    assert first_body["notes"] == "Corrected farmer observation."
    assert first_body["reason"] == "I selected the wrong date."

    replay = client.post(
        base_url,
        headers=_headers(token, first_key),
        json=_payload(),
    )
    assert replay.status_code == 201
    assert replay.json() == first_body

    second = client.post(
        base_url,
        headers=_headers(token, uuid4()),
        json=_payload(
            first_body["id"],
            observation_date="2026-12-01",
            category="soil",
            notes="Second corrected snapshot",
            reason="The category also needed correction",
        ),
    )
    assert second.status_code == 201

    history = client.get(base_url, headers=_headers(token))
    assert history.status_code == 200
    body = history.json()
    assert body["original"] == original
    assert [item["id"] for item in body["corrections"]] == [
        first_body["id"], second.json()["id"]
    ]
    assert body["latest"] == {
        "source": "correction",
        "observation_id": original["id"],
        "correction_id": second.json()["id"],
        "crop_cycle_id": crop["id"],
        "observation_date": "2026-12-01",
        "category": "soil",
        "notes": "Second corrected snapshot",
        "created_at": second.json()["created_at"],
    }
    assert "idempotency" not in history.text

    # Step 29B1 intentionally leaves existing Flutter-compatible reads original.
    detail = client.get(
        f"/api/v1/crops/{crop['id']}/observations/{original['id']}",
        headers=_headers(token),
    )
    timeline = client.get(
        f"/api/v1/crops/{crop['id']}/observations", headers=_headers(token)
    )
    assert detail.json() == original
    assert timeline.json() == [original]
    with test_session_factory() as db:
        assert db.scalar(select(func.count()).select_from(CropObservation)) == 1
        assert db.scalar(
            select(func.count()).select_from(CropObservationCorrection)
        ) == 2
        assert db.get(CropObservation, original["id"]).notes == "Original farmer note"


def test_empty_and_paginated_history_always_returns_independent_latest(
    client: TestClient,
) -> None:
    token = _login(client, "correction-history@example.com")
    crop, original = _graph(client, token)
    url = _url(crop, original)
    empty = client.get(url, headers=_headers(token)).json()
    assert empty["corrections"] == []
    assert empty["latest"]["source"] == "original"
    assert empty["latest"]["correction_id"] is None
    predecessor = None
    created = []
    for index in range(3):
        response = client.post(
            url,
            headers=_headers(token, uuid4()),
            json=_payload(
                predecessor,
                notes=f"Correction {index}",
                reason=f"Reason {index}",
            ),
        )
        assert response.status_code == 201
        created.append(response.json())
        predecessor = response.json()["id"]
    page = client.get(f"{url}?limit=1&offset=1", headers=_headers(token)).json()
    assert [item["id"] for item in page["corrections"]] == [created[1]["id"]]
    assert page["latest"]["correction_id"] == created[2]["id"]
    assert page["limit"] == 1 and page["offset"] == 1


def test_stale_and_invalid_predecessors_are_distinguished(client: TestClient) -> None:
    token = _login(client, "correction-predecessor@example.com")
    crop, observation = _graph(client, token)
    _, other_observation = _graph(client, token, "Other")
    url = _url(crop, observation)
    first = client.post(
        url, headers=_headers(token, uuid4()), json=_payload()
    ).json()
    second = client.post(
        url,
        headers=_headers(token, uuid4()),
        json=_payload(first["id"], notes="Second", reason="Second reason"),
    )
    assert second.status_code == 201
    for predecessor in (None, first["id"]):
        stale = client.post(
            url,
            headers=_headers(token, uuid4()),
            json=_payload(predecessor, notes="Stale", reason="Stale reason"),
        )
        assert stale.status_code == 409
        assert stale.json() == {
            "detail": "Correction conflicts with the current history state."
        }
    missing = client.post(
        url,
        headers=_headers(token, uuid4()),
        json=_payload(999_999),
    )
    assert missing.status_code == 404
    assert missing.json() == {"detail": "Correction predecessor not found."}

    other_url = (
        f"/api/v1/crops/{other_observation['crop_cycle_id']}/observations/"
        f"{other_observation['id']}/corrections"
    )
    wrong_base = client.post(
        other_url,
        headers=_headers(token, uuid4()),
        json=_payload(first["id"]),
    )
    assert wrong_base.status_code == 404


def test_owner_isolation_and_cross_account_key_safety(client: TestClient) -> None:
    owner = _login(client, "correction-owner@example.com")
    other = _login(client, "correction-other@example.com")
    crop, observation = _graph(client, owner, "Owner")
    other_crop, other_observation = _graph(client, other, "Other")
    key = uuid4()
    assert client.post(
        _url(crop, observation), headers=_headers(owner, key), json=_payload()
    ).status_code == 201

    foreign_url = _url(crop, observation)
    missing_url = "/api/v1/crops/999999/observations/999999/corrections"
    for method in ("get", "post"):
        kwargs = {"headers": _headers(other, uuid4())}
        if method == "post":
            kwargs["json"] = _payload()
        foreign = getattr(client, method)(foreign_url, **kwargs)
        missing = getattr(client, method)(missing_url, **kwargs)
        assert foreign.status_code == missing.status_code == 404
        assert foreign.json() == missing.json() == {"detail": "Observation not found."}

    reused = client.post(
        _url(other_crop, other_observation),
        headers=_headers(other, key),
        json=_payload(),
    )
    assert reused.status_code == 409
    assert reused.json() == {
        "detail": "Correction conflicts with the current history state."
    }
    assert str(observation["id"]) not in reused.text
    assert "Original farmer note" not in reused.text


def test_same_key_different_request_or_base_conflicts_without_new_row(
    client: TestClient, test_session_factory: sessionmaker[Session]
) -> None:
    token = _login(client, "correction-key-conflict@example.com")
    crop, observation = _graph(client, token, "First")
    other_crop, other_observation = _graph(client, token, "Second")
    key = uuid4()
    assert client.post(
        _url(crop, observation), headers=_headers(token, key), json=_payload()
    ).status_code == 201
    changed = client.post(
        _url(crop, observation),
        headers=_headers(token, key),
        json=_payload(notes="Different normalized content"),
    )
    different_base = client.post(
        _url(other_crop, other_observation),
        headers=_headers(token, key),
        json=_payload(),
    )
    assert changed.status_code == different_base.status_code == 409
    with test_session_factory() as db:
        assert db.scalar(
            select(func.count()).select_from(CropObservationCorrection)
        ) == 1


@pytest.mark.parametrize(
    "payload",
    [
        {**_payload(), "supersedes_correction_id": 0},
        {**_payload(), "observation_date": "2026-W48-5"},
        {**_payload(), "observation_date": "２０２６-１１-３０"},
        {**_payload(), "category": "disease"},
        {**_payload(), "notes": "   "},
        {**_payload(), "notes": "x" * 10_001},
        {**_payload(), "reason": "\t"},
        {**_payload(), "reason": "x" * 2_001},
        {**_payload(), "user_id": 1},
    ],
)
def test_invalid_payloads_are_422_and_do_not_insert(
    client: TestClient,
    test_session_factory: sessionmaker[Session],
    payload: dict,
) -> None:
    token = _login(client, f"correction-invalid-{abs(hash(str(payload))) }@example.com")
    crop, observation = _graph(client, token)
    response = client.post(
        _url(crop, observation),
        headers=_headers(token, uuid4()),
        json=payload,
    )
    assert response.status_code == 422
    assert all("input" not in item for item in response.json()["detail"])
    with test_session_factory() as db:
        assert db.scalar(
            select(func.count()).select_from(CropObservationCorrection)
        ) == 0


@pytest.mark.parametrize("key", [None, "not-a-uuid", "00000000-0000-0000-0000-00000000000z"])
def test_missing_or_invalid_idempotency_key_is_422(
    client: TestClient, key: str | None
) -> None:
    token = _login(client, f"correction-header-{key}@example.com")
    crop, observation = _graph(client, token)
    response = client.post(
        _url(crop, observation), headers=_headers(token, key), json=_payload()
    )
    assert response.status_code == 422


@pytest.mark.parametrize(
    "path",
    [
        "/api/v1/crops/0/observations/1/corrections",
        "/api/v1/crops/1/observations/0/corrections",
        "/api/v1/crops/1/observations/1/corrections?limit=0",
        "/api/v1/crops/1/observations/1/corrections?limit=101",
        "/api/v1/crops/1/observations/1/corrections?offset=-1",
    ],
)
def test_path_and_pagination_bounds_are_422(client: TestClient, path: str) -> None:
    token = _login(client, f"correction-bounds-{abs(hash(path))}@example.com")
    assert client.get(path, headers=_headers(token)).status_code == 422


def test_routes_require_authentication(client: TestClient) -> None:
    url = "/api/v1/crops/1/observations/1/corrections"
    assert client.get(url).status_code == 401
    assert client.post(url, headers={"Idempotency-Key": str(uuid4())}, json=_payload()).status_code == 401


def test_route_sanitizes_service_errors(
    client: TestClient, monkeypatch: pytest.MonkeyPatch
) -> None:
    token = _login(client, "correction-error@example.com")
    crop, observation = _graph(client, token)

    def fail(*_args, **_kwargs):
        raise CropObservationCorrectionServiceError("secret SQL")

    monkeypatch.setattr(
        "app.api.v1.endpoints.crop_observation_corrections.create_crop_observation_correction",
        fail,
    )
    response = client.post(
        _url(crop, observation), headers=_headers(token, uuid4()), json=_payload()
    )
    assert response.status_code == 500
    assert response.json() == {
        "detail": "Unable to process the correction operation at this time."
    }
    assert "secret" not in response.text


def test_openapi_documents_secure_additive_contract(client: TestClient) -> None:
    schema = client.get("/openapi.json").json()
    path = schema["paths"][
        "/api/v1/crops/{crop_cycle_id}/observations/{observation_id}/corrections"
    ]
    assert set(path) >= {"post", "get"}
    for operation in (path["post"], path["get"]):
        assert operation["security"] == [{"HTTPBearer": []}]
        assert {"401", "404", "409", "422"}.issubset(operation["responses"])
    headers = [item for item in path["post"]["parameters"] if item["in"] == "header"]
    assert any(item["name"] == "Idempotency-Key" and item["required"] for item in headers)
    response_schema = schema["components"]["schemas"]["CropObservationCorrectionResponse"]
    assert "idempotency_key" not in response_schema["properties"]
```

#### `backend/tests/test_crop_observation_correction_postgres_integration.py`

```python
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
```

#### `backend/tests/test_crop_observation_correction_migration_postgres.py`

```python
"""Opt-in Alembic round trip for a separately verified disposable database."""
import os
from pathlib import Path
import subprocess
import sys

import pytest
from sqlalchemy import create_engine, inspect


pytestmark = pytest.mark.skipif(
    os.environ.get("RUN_POSTGRES_MIGRATION_INTEGRATION") != "1",
    reason=(
        "Set RUN_POSTGRES_MIGRATION_INTEGRATION=1 and "
        "POSTGRES_MIGRATION_DATABASE_URL only for a verified disposable database."
    ),
)


def test_disposable_postgres_upgrade_downgrade_reupgrade() -> None:
    database_url = os.environ.get("POSTGRES_MIGRATION_DATABASE_URL")
    assert database_url and database_url.startswith("postgresql")
    backend_dir = Path(__file__).resolve().parents[1]
    environment = {**os.environ, "DATABASE_URL": database_url}

    def alembic(*arguments: str) -> None:
        subprocess.run(
            [sys.executable, "-m", "alembic", *arguments],
            cwd=backend_dir,
            env=environment,
            check=True,
            capture_output=True,
            text=True,
        )

    alembic("upgrade", "head")
    engine = create_engine(database_url)
    try:
        assert "crop_observation_corrections" in inspect(engine).get_table_names()
        alembic("downgrade", "7c4f1e8a9b2d")
        assert "crop_observation_corrections" not in inspect(engine).get_table_names()
        alembic("upgrade", "head")
        assert "crop_observation_corrections" in inspect(engine).get_table_names()
    finally:
        engine.dispose()
```
<!-- END EMBEDDED BACKEND FILES -->

## 5. Complete Alembic migration

The migration is included verbatim in section 4 as `backend/alembic/versions/91d6c2f47a10_create_crop_observation_corrections.py`. It follows `7c4f1e8a9b2d`, creates only correction objects, and warns that downgrade destroys correction rows.

## 6. Complete focused tests

All new correction schema/model/service/API/PostgreSQL/migration tests are included verbatim in section 4. Existing test fixture teardown was narrowly adjusted for SQLite’s populated self-reference drop limitation; runtime FK enforcement remains enabled.

## 7. Database constraints and indexes

- Base Observation FK: `ON DELETE RESTRICT`.
- Composite same-base predecessor FK: `ON DELETE RESTRICT`.
- Category, trimmed nonblank notes/reason, and no-self-reference checks.
- Unique UUID idempotency key.
- Partial unique first-correction index.
- Unique successor per predecessor.
- Unique `(observation_id, id)` target for the composite FK.
- History index `(observation_id, created_at, id)`.

## 8. Correction-chain invariants

The first correction requires a null predecessor and is allowed only for an empty chain. Later corrections must identify the current latest correction. Stale authorized predecessors return 409; invisible/mismatched predecessors return sanitized 404. Rows are immutable and complete snapshots. The original Observation is never updated and correction creation never creates a base Observation.

## 9. Ownership and isolation

Every route uses the existing Bearer dependency. The service locks/validates owned CropCycle, then base Observation, then latest correction. Foreign/missing base resources are indistinguishable. Correction history is owner-scoped and idempotency conflicts reveal no foreign IDs/content.

## 10. Idempotency semantics

Every POST requires a UUID `Idempotency-Key`. Identical normalized replay returns the original representation with HTTP 201. Different content/scope under the same key returns sanitized 409. The key is globally unique in the database, never returned, and concurrency relies on database uniqueness rather than process-local state.

## 11. API request and response contracts

- `POST /api/v1/crops/{crop_cycle_id}/observations/{observation_id}/corrections`: HTTP 201.
- `GET /api/v1/crops/{crop_cycle_id}/observations/{observation_id}/corrections`: HTTP 200.
- History corrections use bounded `limit`/`offset`, deterministic ascending order, and an independently resolved `latest` representation.
- Errors: 401 authentication, owner-scoped 404, 409 conflict, 422 validation, sanitized 500.

## 12. Backward-compatibility verification

Tests prove existing Observation detail and timeline still return original values after correction rows exist; response shapes are unchanged; correction rows do not appear as timeline duplicates; base Observation count remains stable; and restrictive parent deletion remains covered by the existing suite.

## 13. Exact commands and exit codes

```powershell
# From backend/
.\.venv\Scripts\python.exe -m pytest -q `
  tests/test_crop_observation_correction_schema.py `
  tests/test_crop_observation_correction_model.py `
  tests/test_crop_observation_correction_service.py `
  tests/test_crop_observation_correction_api.py `
  tests/test_crop_observation_correction_postgres_integration.py `
  tests/test_crop_observation_correction_migration_postgres.py -rs
# Exit 0: 79 passed, 2 skipped, 1 warning.

.\.venv\Scripts\python.exe -m pytest -q `
  tests/test_crop_observation_correction_schema.py `
  tests/test_crop_observation_correction_model.py `
  tests/test_crop_observation_correction_service.py `
  tests/test_crop_observation_correction_api.py `
  tests/test_crop_observation_schema.py `
  tests/test_crop_observation_model.py `
  tests/test_crop_observation_service.py `
  tests/test_crop_observation_api.py -rs
# Exit 0: 176 passed, 1 warning.

.\.venv\Scripts\python.exe -m compileall -q app tests
# Exit 0; no output.

.\.venv\Scripts\python.exe -m alembic heads
# Exit 0: 91d6c2f47a10 (head)

.\.venv\Scripts\python.exe -m alembic upgrade head --sql
.\.venv\Scripts\python.exe -m alembic downgrade 91d6c2f47a10:7c4f1e8a9b2d --sql
# Both exit 0; PostgreSQL offline SQL generated without connecting.

.\.venv\Scripts\python.exe -m pytest -q -rs
# Exit 0: 375 passed, 7 skipped, 1 warning in 26.93s.

# From repository root
git rev-parse HEAD
git status --short
git diff --check
git diff --stat
git ls-files --others --exclude-standard
```

`git rev-parse HEAD`, status, diff check/stat, and untracked inventory all exited 0. `git diff --check` reported no whitespace errors, only LF→CRLF working-copy warnings. The programmatic evidence comparison passed for all 16 embedded backend files after newline normalization.

## 14. Focused and full backend totals

Focused correction plus existing Observation suite: **176 passed**, exit 0.
Full backend suite: **375 passed, 7 skipped**, exit 0, with one existing Starlette TestClient deprecation warning.

## 15. PostgreSQL runtime status

Offline PostgreSQL upgrade and single-revision downgrade SQL generation passed. Real PostgreSQL correction locks/concurrency and the disposable migration round trip were not run because no verified disposable PostgreSQL database was configured. Their two opt-in modules were skipped. No user or development database was touched.

## 16. Known limitations

- Existing Observation reads intentionally remain original-only until a coordinated Flutter/backend step.
- Offset history pagination is not snapshot-consistent during concurrent inserts.
- PostgreSQL row-lock/concurrency and runtime migration behavior remain unverified in a real isolated instance.
- Archive/restore, erasure, Flutter, Chrome correction, and Android correction functionality remain unimplemented.

## 17. Final Git state

Final HEAD remains `cd90ae1faeb8f42d06d8fcd889d32d25a471a758`.

```text
 M README.md
 M backend/app/api/v1/router.py
 M backend/app/db/models/__init__.py
 M backend/app/db/models/crop_observation.py
 M backend/app/main.py
 M backend/tests/conftest.py
 M docs/AGROCREW_PROJECT_HANDOVER.md
?? AgroCrew-Step-28B-Crop-Observation-Backend-Review-Evidence.md
?? AgroCrew-Step-28B1-Observation-Date-Contract-Review-Evidence.md
?? AgroCrew-Step-28C-Flutter-Observation-Data-Layer-Review-Evidence.md
?? AgroCrew-Step-28D1-Observation-Inspection-Safety-Review-Evidence.md
?? AgroCrew-Step-28E-Observation-Integration-Review-Evidence.md
?? AgroCrew-Step-28F-Crop-Monitoring-Final-Audit-Review-Evidence.md
?? AgroCrew-Step-29A-Lifecycle-Retention-Design-Review-Evidence.md
?? AgroCrew-Step-29B1-Observation-Correction-Backend-Review-Evidence.md
?? backend/alembic/versions/91d6c2f47a10_create_crop_observation_corrections.py
?? backend/app/api/v1/endpoints/crop_observation_corrections.py
?? backend/app/db/models/crop_observation_correction.py
?? backend/app/schemas/crop_observation_correction.py
?? backend/app/services/crop_observation_correction_service.py
?? backend/tests/test_crop_observation_correction_api.py
?? backend/tests/test_crop_observation_correction_migration_postgres.py
?? backend/tests/test_crop_observation_correction_model.py
?? backend/tests/test_crop_observation_correction_postgres_integration.py
?? backend/tests/test_crop_observation_correction_schema.py
?? backend/tests/test_crop_observation_correction_service.py
?? docs/phase6-step29a-observation-lifecycle-retention-design.md
?? docs/phase6-step29b1-observation-correction-backend.md
```

`README.md`, project handover, Step 28 evidence, and Step 29A documents were pre-existing work and were preserved. Step 29B1 changed only the backend model registration/relationship, router/CORS registration, isolated test fixture teardown, and the new correction implementation/migration/tests/documentation listed above.

No real user records, credentials, tokens, database URLs, or secrets are included. No manual project actions are required. User-directed manual testing remains postponed.
