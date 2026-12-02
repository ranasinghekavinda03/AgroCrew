# AgroCrew Step 29B2.1 — Archive Source and Contract Audit Evidence

Date: 2026-12-02  
Audited HEAD: `3a8e6da22573fe97934ef135e81a989ee526f1f7`  
Step 29B2 base: `783491698eff6e5b69ae3bffbeb255f5a59dc699`  
Verdict: **PASS WITH WARNINGS**

## 1. Audit scope and repository state

This audit verifies the committed Step 29B2 implementation without adding production behavior. The initial worktree contained unrelated tracked edits in `README.md`, `docs/AGROCREW_PROJECT_HANDOVER.md`, and `docs/phase6-step29b1-observation-correction-backend.md`, plus historical untracked evidence and Step 29A documentation. Those files were preserved and not staged, committed, reset, restored, or deleted.

The Step 29B2 range is the ten commits from `279f376` through `3a8e6da`. The exact implementation inventory is the eight production Python files, one migration, six Step 29B2 test files, and implementation documentation embedded below. This audit adds one test-only file, `backend/tests/test_crop_cycle_archive_service.py`, and adds the Flutter collection transition note to the Step 29B2 implementation document.

## 2. Model and migration audit

- `archived_at` is nullable `DateTime(timezone=True)`; NULL means unarchived.
- `version` is a non-null Integer with Python and server defaults of 1.
- `ck_crop_cycles_version_positive` enforces `version > 0`.
- The four statuses remain exactly planned, active, harvested, and cancelled.
- Migration `4c8e29b2a731` follows `91d6c2f47a10` and adds only the two columns, check constraint, and composite index.
- Existing rows receive version 1 and no inferred archive timestamp. Observation and Correction tables/data are untouched.
- Model metadata and migration definitions agree on column types/nullability/default, constraint name, and index columns.
- Downgrade drops only the new index, constraint, and columns; it is intentionally data-losing for archive/version state and was reviewed but not executed.
- The composite index matches the owner/farm access path and is strongest for the NULL archive partition. For `archived=true`, varying non-null timestamps may limit its usefulness for satisfying the final `created_at, id` ordering; this is a performance caveat, not a correctness defect.

## 3. Archive and restore transaction audit

Both endpoints require the existing bearer dependency. The service queries through CropCycle → Farm owner scope and applies `FOR UPDATE` to the CropCycle. `CropCycleArchiveRequest` forbids extras and uses `StrictInt(gt=0)`, rejecting booleans, strings, floats, zero, and negatives.

The version comparison occurs before archive-state handling. Stale requests roll back and return sanitized 409. Archive assigns SQL `now()`; restore assigns NULL. A real transition increments once, commits, and refreshes. A current-version no-op rolls back the read transaction to release its lock without changing timestamp or version. Database exceptions roll back and are converted to an empty-detail service exception, which the endpoint exposes as sanitized 500.

The Restore endpoint declares a non-default `Annotated[CropCycleArchiveRequest, Body()]` parameter, so FastAPI marks and validates the DELETE request body as required. OpenAPI assertions cover PUT and DELETE request bodies, authentication, and 200/401/404/409/422 responses. The ordinary CropCycle DELETE route and restrictive deletion handling are unchanged.

## 4. Ordinary PUT and collection audit

Ordinary PUT retains the original full-replacement schema and does not require `expected_version`. Create/update schemas forbid `archived_at` and `version`. An unarchived PUT increments version once; archived PUT returns 409 before field assignment. Existing status/date/positive-ID validation is unchanged. PUT remains last-writer-wins.

List queries default to `archived=false`; explicit false and true predicates are applied in SQL before ordering, offset, and limit. Optional owned `farm_id` filtering composes with the archive partition. Ordering remains ascending `created_at, id`. Invalid boolean text returns 422, other owners are excluded, and direct detail GET remains archive-state agnostic.

The Flutter decoder tolerates additive fields, but the current collection does not request `archived=true`. Archived CropCycles therefore disappear from My Crop Cycles until restored or a later Flutter Archive UI is implemented.

## 5. Observation, Correction, ownership, and deletion audit

Observation creation resolves and locks the owned CropCycle first, then rejects an archived parent before insert. Correction creation preserves CropCycle → base Observation → chain-tail lock ordering. It resolves an exact committed idempotency replay after ownership/base locks but before the archive check, allowing the original 201 representation without a mutation. Changed-body reuse conflicts; a new key on an archived parent conflicts before predecessor/tail mutation logic. Foreign ownership is resolved before idempotency lookup, preventing key-based disclosure.

History reads remain available. Childless archived CropCycle deletion remains 204. Archived CropCycles with Observations remain protected by the unchanged restrictive FK and 409 mapping. No cascade, force delete, archive erasure, or restore rewrite exists.

## 6. Locking and PostgreSQL boundary

CropCycle is the first lock for PUT, Archive, Restore, Observation creation, and Correction creation. A child write that wins first may commit and remain history; Archive then observes it after acquiring the parent. A child write starting after Archive commits sees `archived_at` and is rejected. Stale lifecycle versions cannot overwrite newer state. Correction subordinate locks do not invert the common parent-first order.

SQLite/API tests prove validation, state transitions, rollback calls, and persistence outcomes, but not PostgreSQL row-lock scheduling. The opt-in PostgreSQL test verifies real schema/timestamp behavior and archive-versus-Observation serialization. It does not yet exercise every documented race (archive versus PUT/Correction, restore versus archive, dual Archive/Restore, or explicit transaction rollback). Those remain honest opt-in coverage gaps; no unverified PostgreSQL database was used.

## 7. Backend test coverage matrix

| Requirement | Exact automated test |
|---|---|
| Model defaults and timezone/check metadata | `test_crop_cycle_persists_all_fields_and_generated_values`, `test_crop_cycle_metadata_matches_expected_schema`, `test_crop_cycle_version_must_be_positive` |
| Migration ancestry/additive metadata | `test_archive_migration_follows_correction_head_and_metadata_is_additive` |
| Archive/Restore transitions, status, increments, no-ops | `test_archive_restore_noops_stale_versions_and_status_preservation` |
| Stale lifecycle rollback/no commit | `test_lifecycle_stale_version_rolls_back_without_commit` |
| No-op lock release/no write | `test_lifecycle_current_version_noop_releases_lock_without_write` |
| Commit failure rollback/sanitization | `test_lifecycle_commit_failure_rolls_back_and_sanitizes` |
| Ownership 404/authentication/strict 422 | `test_archive_auth_ownership_not_found_and_validation` |
| Archive partitions, farm composition, order/pagination/isolation | `test_archive_partition_filter_farm_pagination_order_and_isolation` |
| Ordinary PUT compatibility/version | `test_get_put_delete_ownership_and_full_replacement`, `test_invalid_create_payloads_do_not_persist` |
| Archived PUT/Observation rejection and no insert | `test_archived_crop_blocks_put_and_observation_without_side_effects` |
| Correction rejection/replay/history | `test_archived_correction_rejects_new_but_allows_identical_replay_and_reads` |
| Cross-account key safety | `test_owner_isolation_and_cross_account_key_safety` |
| Deletion restrictions/history survival | `test_archive_preserves_existing_restrictive_delete_behavior` |
| DELETE body/OpenAPI security | `test_archive_openapi_documents_delete_body_and_security` |
| PostgreSQL migration round trip | `test_disposable_postgres_archive_upgrade_downgrade_reupgrade` (opt-in skipped) |
| PostgreSQL archive/Observation serialization | `test_real_postgres_archive_schema_timestamp_and_lock_serialization` (opt-in skipped) |

## 8. Fresh verification

- Focused audit suite: **135 passed**, one existing warning, exit 0.
- Complete backend regression: **394 passed, 9 skipped**, one existing warning, exit 0.
- `python -m compileall -q app tests`: exit 0.
- `python -m alembic heads`: exit 0; `4c8e29b2a731 (head)`.
- PostgreSQL offline `alembic upgrade head --sql`: exit 0 and emitted the expected additive DDL.
- Runtime PostgreSQL and migration mutation tests remained skipped because disposable-database flags were absent.

## 9. Source completeness verification

Snapshot format uses explicit SOURCE-BEGIN/SOURCE-END markers and four-backtick fences. Comparison canonicalization converts CRLF/CR to LF and ignores only one terminal newline introduced by file/fence representation.

- Embedded file count: **17**
- Expected file count: **17**
- Programmatic comparison passes: **17**
- Programmatic comparison failures: **0**
- Evidence self-embedding: **excluded**

## 10. Complete source snapshots

### 1. `backend/app/db/models/crop_cycle.py`

<!-- SOURCE-BEGIN backend/app/db/models/crop_cycle.py -->
````python
from datetime import date, datetime
from typing import TYPE_CHECKING

from sqlalchemy import CheckConstraint, Date, DateTime, ForeignKey, Index, Integer, String, Text, func
from sqlalchemy.orm import Mapped, mapped_column, relationship, validates

from app.db.base import Base

if TYPE_CHECKING:
    from app.db.models.crop_observation import CropObservation
    from app.db.models.farm import Farm


CROP_CYCLE_STATUSES = ("planned", "active", "harvested", "cancelled")


class CropCycle(Base):
    __tablename__ = "crop_cycles"
    __table_args__ = (
        CheckConstraint(
            "length(trim(crop_type)) > 0",
            name="crop_type_not_blank",
        ),
        CheckConstraint(
            "expected_harvest_date IS NULL OR expected_harvest_date >= planting_date",
            name="harvest_not_before_planting",
        ),
        CheckConstraint(
            "status IN ('planned', 'active', 'harvested', 'cancelled')",
            name="status_valid",
        ),
        CheckConstraint(
            "plant_count IS NULL OR plant_count > 0",
            name="plant_count_positive",
        ),
        CheckConstraint("version > 0", name="version_positive"),
        Index(
            "ix_crop_cycles_farm_archive_order",
            "farm_id",
            "archived_at",
            "created_at",
            "id",
        ),
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    farm_id: Mapped[int] = mapped_column(
        ForeignKey("farms.id", ondelete="RESTRICT"),
        nullable=False,
        index=True,
    )
    crop_type: Mapped[str] = mapped_column(String(128), nullable=False)
    variety: Mapped[str | None] = mapped_column(String(128), nullable=True)
    planting_date: Mapped[date] = mapped_column(Date, nullable=False)
    expected_harvest_date: Mapped[date | None] = mapped_column(Date, nullable=True)
    status: Mapped[str] = mapped_column(
        String(16),
        nullable=False,
        default="planned",
        server_default="planned",
    )
    plant_count: Mapped[int | None] = mapped_column(Integer, nullable=True)
    notes: Mapped[str | None] = mapped_column(Text, nullable=True)
    archived_at: Mapped[datetime | None] = mapped_column(
        DateTime(timezone=True),
        nullable=True,
    )
    version: Mapped[int] = mapped_column(
        Integer,
        nullable=False,
        default=1,
        server_default="1",
    )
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

    farm: Mapped["Farm"] = relationship(back_populates="crop_cycles")
    observations: Mapped[list["CropObservation"]] = relationship(
        back_populates="crop_cycle",
        passive_deletes="all",
    )

    @validates("crop_type")
    def normalize_crop_type(self, _key: str, value: str | None) -> str | None:
        if value is None:
            return None
        normalized = value.strip()
        if not normalized:
            raise ValueError("Crop type must not be empty.")
        return normalized

````
<!-- SOURCE-END backend/app/db/models/crop_cycle.py -->

### 2. `backend/app/schemas/crop_cycle.py`

<!-- SOURCE-BEGIN backend/app/schemas/crop_cycle.py -->
````python
from datetime import date, datetime
from typing import Literal

from pydantic import BaseModel, ConfigDict, Field, StrictInt, field_validator, model_validator


CropStatus = Literal["planned", "active", "harvested", "cancelled"]
NOTES_MAX_LENGTH = 10_000


class CropCycleFields(BaseModel):
    model_config = ConfigDict(extra="forbid", allow_inf_nan=False)

    crop_type: str = Field(min_length=1, max_length=128)
    variety: str | None = Field(default=None, max_length=128)
    planting_date: date
    expected_harvest_date: date | None = None
    status: CropStatus
    plant_count: StrictInt | None = Field(default=None, gt=0)
    notes: str | None = Field(default=None, max_length=NOTES_MAX_LENGTH)

    @field_validator("planting_date", "expected_harvest_date", mode="before")
    @classmethod
    def accept_iso_calendar_dates_only(cls, value):
        # Pydantic otherwise accepts a datetime string for a date field.
        if value is None:
            return None
        if isinstance(value, date) and not isinstance(value, datetime):
            return value
        if not isinstance(value, str) or len(value) != 10:
            raise ValueError("Date must use the YYYY-MM-DD format.")
        try:
            return date.fromisoformat(value)
        except ValueError:
            raise ValueError("Date must use the YYYY-MM-DD format.") from None

    @field_validator("crop_type")
    @classmethod
    def normalize_crop_type(cls, value: str) -> str:
        value = value.strip()
        if not value:
            raise ValueError("Crop type must not be empty.")
        return value

    @field_validator("variety")
    @classmethod
    def normalize_variety(cls, value: str | None) -> str | None:
        if value is None:
            return None
        value = value.strip()
        return value or None

    @model_validator(mode="after")
    def harvest_after_planting(self):
        if self.expected_harvest_date and self.expected_harvest_date < self.planting_date:
            raise ValueError("Expected harvest date must not precede planting date.")
        return self


class CropCycleCreate(CropCycleFields):
    farm_id: StrictInt = Field(gt=0)
    status: CropStatus = "planned"


class CropCycleUpdate(CropCycleFields):
    """Full replacement; omitted optional fields are cleared to null."""


class CropCycleArchiveRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    expected_version: StrictInt = Field(gt=0)


class CropCycleResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: int
    farm_id: int
    crop_type: str
    variety: str | None
    planting_date: date
    expected_harvest_date: date | None
    status: CropStatus
    plant_count: int | None
    notes: str | None
    archived_at: datetime | None
    version: int
    created_at: datetime
    updated_at: datetime

````
<!-- SOURCE-END backend/app/schemas/crop_cycle.py -->

### 3. `backend/app/services/crop_cycle_service.py`

<!-- SOURCE-BEGIN backend/app/services/crop_cycle_service.py -->
````python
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

````
<!-- SOURCE-END backend/app/services/crop_cycle_service.py -->

### 4. `backend/app/services/crop_observation_service.py`

<!-- SOURCE-BEGIN backend/app/services/crop_observation_service.py -->
````python
from sqlalchemy import select
from sqlalchemy.exc import SQLAlchemyError
from sqlalchemy.orm import Session

from app.db.models.crop_cycle import CropCycle
from app.db.models.crop_observation import CropObservation
from app.db.models.farm import Farm
from app.schemas.crop_observation import CropObservationCreate


class CropObservationServiceError(Exception):
    """An observation operation failed without exposing database details."""


class CropObservationArchivedError(CropObservationServiceError):
    """A new observation was attempted on an archived crop cycle."""


def _owned_crop_query(owner_id: int, crop_cycle_id: int):
    return select(CropCycle).join(Farm).where(
        CropCycle.id == crop_cycle_id,
        CropCycle.farm_id == Farm.id,
        Farm.user_id == owner_id,
    )


def create_crop_observation(
    db: Session,
    owner_id: int,
    crop_cycle_id: int,
    data: CropObservationCreate,
) -> CropObservation | None:
    try:
        crop = db.scalar(
            _owned_crop_query(owner_id, crop_cycle_id).with_for_update()
        )
        if crop is None:
            return None
        if crop.archived_at is not None:
            raise CropObservationArchivedError

        observation = CropObservation(
            crop_cycle_id=crop.id,
            **data.model_dump(),
        )
        db.add(observation)
        db.commit()
        db.refresh(observation)
        return observation
    except CropObservationArchivedError:
        db.rollback()
        raise
    except SQLAlchemyError:
        db.rollback()
        raise CropObservationServiceError from None


def list_user_crop_observations(
    db: Session,
    owner_id: int,
    crop_cycle_id: int,
    *,
    limit: int = 100,
    offset: int = 0,
) -> list[CropObservation] | None:
    try:
        if db.scalar(_owned_crop_query(owner_id, crop_cycle_id)) is None:
            return None

        return list(
            db.scalars(
                select(CropObservation)
                .where(CropObservation.crop_cycle_id == crop_cycle_id)
                .order_by(
                    CropObservation.observation_date.desc(),
                    CropObservation.created_at.desc(),
                    CropObservation.id.desc(),
                )
                .offset(offset)
                .limit(limit)
            )
        )
    except SQLAlchemyError:
        db.rollback()
        raise CropObservationServiceError from None


def get_user_crop_observation(
    db: Session,
    owner_id: int,
    crop_cycle_id: int,
    observation_id: int,
) -> CropObservation | None:
    try:
        return db.scalar(
            select(CropObservation)
            .join(CropCycle)
            .join(Farm)
            .where(
                CropObservation.id == observation_id,
                CropObservation.crop_cycle_id == crop_cycle_id,
                CropCycle.id == crop_cycle_id,
                CropCycle.farm_id == Farm.id,
                Farm.user_id == owner_id,
            )
        )
    except SQLAlchemyError:
        db.rollback()
        raise CropObservationServiceError from None

````
<!-- SOURCE-END backend/app/services/crop_observation_service.py -->

### 5. `backend/app/services/crop_observation_correction_service.py`

<!-- SOURCE-BEGIN backend/app/services/crop_observation_correction_service.py -->
````python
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

````
<!-- SOURCE-END backend/app/services/crop_observation_correction_service.py -->

### 6. `backend/app/api/v1/endpoints/crops.py`

<!-- SOURCE-BEGIN backend/app/api/v1/endpoints/crops.py -->
````python
from typing import Annotated

from fastapi import APIRouter, Body, Depends, HTTPException, Path, Query, Response, status
from sqlalchemy.orm import Session

from app.api.dependencies import get_current_user
from app.db.models.user import User
from app.db.session import get_db
from app.schemas.crop_cycle import (
    CropCycleArchiveRequest,
    CropCycleCreate,
    CropCycleResponse,
    CropCycleUpdate,
)
from app.services.crop_cycle_service import (
    CropCycleArchivedError,
    CropCycleConflictError,
    CropCycleServiceError,
    CropCycleVersionConflictError,
    create_crop_cycle,
    delete_user_crop_cycle,
    get_user_crop_cycle,
    list_user_crop_cycles,
    set_user_crop_cycle_archive_state,
    update_user_crop_cycle,
)
from app.services.farm_service import FarmServiceError, get_user_farm


router = APIRouter(prefix="/crops")
CropId = Annotated[int, Path(gt=0, description="The crop cycle's generated ID.")]
ERROR_RESPONSES = {
    401: {"description": "Missing or invalid Bearer access token."},
    404: {"description": "The crop or farm does not exist for this owner."},
    422: {"description": "The request data is invalid."},
}
LIFECYCLE_RESPONSES = {
    **ERROR_RESPONSES,
    409: {"description": "The expected crop version is stale."},
}


def _not_found() -> HTTPException:
    return HTTPException(status_code=404, detail="Crop not found.")


def _unavailable() -> HTTPException:
    return HTTPException(status_code=500, detail="Unable to process the crop operation at this time.")


def _archive_conflict() -> HTTPException:
    return HTTPException(
        status_code=409,
        detail="Crop archive state conflicts with the current version.",
    )


def _archived_mutation_conflict() -> HTTPException:
    return HTTPException(
        status_code=409,
        detail="Archived crops must be restored before they can be updated.",
    )


@router.post("", response_model=CropCycleResponse, status_code=201,
             responses={401: ERROR_RESPONSES[401], 404: ERROR_RESPONSES[404], 422: ERROR_RESPONSES[422]},
             summary="Create a crop cycle on an owned farm")
def create_owned_crop(data: CropCycleCreate, current_user: User = Depends(get_current_user),
                      db: Session = Depends(get_db)) -> CropCycleResponse:
    try:
        crop = create_crop_cycle(db, current_user.id, data)
    except CropCycleServiceError:
        raise _unavailable() from None
    if crop is None:
        raise HTTPException(status_code=404, detail="Farm not found.")
    return CropCycleResponse.model_validate(crop)


@router.get("", response_model=list[CropCycleResponse], responses={401: ERROR_RESPONSES[401], 404: ERROR_RESPONSES[404], 422: ERROR_RESPONSES[422]},
            summary="List the authenticated farmer's crop cycles",
            description="Limit is bounded to 100; offset is zero-based. Results are ordered by creation time and ID. An optional farm_id must belong to the authenticated farmer.")
def list_owned_crops(limit: Annotated[int, Query(ge=1, le=100)] = 100,
                     offset: Annotated[int, Query(ge=0)] = 0,
                     farm_id: Annotated[int | None, Query(gt=0)] = None,
                     archived: Annotated[bool, Query()] = False,
                     current_user: User = Depends(get_current_user), db: Session = Depends(get_db)) -> list[CropCycleResponse]:
    try:
        if farm_id is not None and get_user_farm(db, current_user.id, farm_id) is None:
            raise HTTPException(status_code=404, detail="Farm not found.")
        crops = list_user_crop_cycles(
            db,
            current_user.id,
            limit=limit,
            offset=offset,
            farm_id=farm_id,
            archived=archived,
        )
    except FarmServiceError:
        raise _unavailable() from None
    except CropCycleServiceError:
        raise _unavailable() from None
    return [CropCycleResponse.model_validate(crop) for crop in crops]


@router.get("/{crop_cycle_id}", response_model=CropCycleResponse, responses=ERROR_RESPONSES,
            summary="Get one crop cycle owned by the authenticated farmer")
def get_owned_crop(crop_cycle_id: CropId, current_user: User = Depends(get_current_user),
                   db: Session = Depends(get_db)) -> CropCycleResponse:
    try:
        crop = get_user_crop_cycle(db, current_user.id, crop_cycle_id)
    except CropCycleServiceError:
        raise _unavailable() from None
    if crop is None:
        raise _not_found()
    return CropCycleResponse.model_validate(crop)


@router.put("/{crop_cycle_id}", response_model=CropCycleResponse, responses=ERROR_RESPONSES,
            summary="Replace one crop cycle owned by the authenticated farmer",
            description="PUT replaces all writable crop fields. Omitted optional fields are cleared. Farm ownership is immutable. Supported statuses are enum validation only; lifecycle transitions are not enforced.")
def replace_owned_crop(crop_cycle_id: CropId, data: CropCycleUpdate,
                       current_user: User = Depends(get_current_user), db: Session = Depends(get_db)) -> CropCycleResponse:
    try:
        crop = update_user_crop_cycle(db, current_user.id, crop_cycle_id, data)
    except CropCycleArchivedError:
        raise _archived_mutation_conflict() from None
    except CropCycleServiceError:
        raise _unavailable() from None
    if crop is None:
        raise _not_found()
    return CropCycleResponse.model_validate(crop)


@router.put(
    "/{crop_cycle_id}/archive",
    response_model=CropCycleResponse,
    responses=LIFECYCLE_RESPONSES,
    summary="Archive one crop cycle owned by the authenticated farmer",
)
def archive_owned_crop(
    crop_cycle_id: CropId,
    data: CropCycleArchiveRequest,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> CropCycleResponse:
    try:
        crop = set_user_crop_cycle_archive_state(
            db,
            current_user.id,
            crop_cycle_id,
            expected_version=data.expected_version,
            archived=True,
        )
    except CropCycleVersionConflictError:
        raise _archive_conflict() from None
    except CropCycleServiceError:
        raise _unavailable() from None
    if crop is None:
        raise _not_found()
    return CropCycleResponse.model_validate(crop)


@router.delete(
    "/{crop_cycle_id}/archive",
    response_model=CropCycleResponse,
    responses=LIFECYCLE_RESPONSES,
    summary="Restore one crop cycle owned by the authenticated farmer",
)
def restore_owned_crop(
    crop_cycle_id: CropId,
    data: Annotated[CropCycleArchiveRequest, Body()],
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> CropCycleResponse:
    try:
        crop = set_user_crop_cycle_archive_state(
            db,
            current_user.id,
            crop_cycle_id,
            expected_version=data.expected_version,
            archived=False,
        )
    except CropCycleVersionConflictError:
        raise _archive_conflict() from None
    except CropCycleServiceError:
        raise _unavailable() from None
    if crop is None:
        raise _not_found()
    return CropCycleResponse.model_validate(crop)


@router.delete("/{crop_cycle_id}", status_code=204, response_class=Response,
               responses={401: ERROR_RESPONSES[401], 404: ERROR_RESPONSES[404], 409: {"description": "The crop cannot be deleted while related records exist."}, 422: ERROR_RESPONSES[422]},
               summary="Delete one crop cycle owned by the authenticated farmer")
def delete_owned_crop(crop_cycle_id: CropId, current_user: User = Depends(get_current_user),
                      db: Session = Depends(get_db)) -> Response:
    try:
        deleted = delete_user_crop_cycle(db, current_user.id, crop_cycle_id)
    except CropCycleConflictError:
        raise HTTPException(status_code=409, detail="Crop cannot be deleted while related records exist.") from None
    except CropCycleServiceError:
        raise _unavailable() from None
    if not deleted:
        raise _not_found()
    return Response(status_code=204)

````
<!-- SOURCE-END backend/app/api/v1/endpoints/crops.py -->

### 7. `backend/app/api/v1/endpoints/crop_observations.py`

<!-- SOURCE-BEGIN backend/app/api/v1/endpoints/crop_observations.py -->
````python
from typing import Annotated

from fastapi import APIRouter, Depends, HTTPException, Path, Query, status
from sqlalchemy.orm import Session

from app.api.dependencies import get_current_user
from app.db.models.user import User
from app.db.session import get_db
from app.schemas.crop_observation import CropObservationCreate, CropObservationResponse
from app.services.crop_observation_service import (
    CropObservationArchivedError,
    CropObservationServiceError,
    create_crop_observation,
    get_user_crop_observation,
    list_user_crop_observations,
)


router = APIRouter(prefix="/crops/{crop_cycle_id}/observations")
CropId = Annotated[int, Path(gt=0, description="The crop cycle's generated ID.")]
ObservationId = Annotated[
    int,
    Path(gt=0, description="The crop observation's generated ID."),
]

ERROR_RESPONSES = {
    401: {"description": "Missing or invalid Bearer access token."},
    404: {"description": "The crop or observation does not exist for this owner."},
    422: {"description": "The request data is invalid."},
    409: {"description": "The archived crop does not accept new observations."},
}


def _crop_not_found() -> HTTPException:
    return HTTPException(status_code=404, detail="Crop not found.")


def _observation_not_found() -> HTTPException:
    return HTTPException(status_code=404, detail="Observation not found.")


def _unavailable() -> HTTPException:
    return HTTPException(
        status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
        detail="Unable to process the observation operation at this time.",
    )


@router.post(
    "",
    response_model=CropObservationResponse,
    status_code=status.HTTP_201_CREATED,
    responses=ERROR_RESPONSES,
    summary="Create a manual observation for an owned crop cycle",
)
def create_owned_crop_observation(
    crop_cycle_id: CropId,
    data: CropObservationCreate,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> CropObservationResponse:
    try:
        observation = create_crop_observation(
            db,
            current_user.id,
            crop_cycle_id,
            data,
        )
    except CropObservationArchivedError:
        raise HTTPException(
            status_code=409,
            detail="Archived crops must be restored before adding observations.",
        ) from None
    except CropObservationServiceError:
        raise _unavailable() from None
    if observation is None:
        raise _crop_not_found()
    return CropObservationResponse.model_validate(observation)


@router.get(
    "",
    response_model=list[CropObservationResponse],
    responses=ERROR_RESPONSES,
    summary="List manual observations for an owned crop cycle",
    description=(
        "Results are ordered by observation date, creation time, and ID, all "
        "descending. Limit is bounded to 100; offset is zero-based."
    ),
)
def list_owned_crop_observations(
    crop_cycle_id: CropId,
    limit: Annotated[int, Query(ge=1, le=100)] = 100,
    offset: Annotated[int, Query(ge=0)] = 0,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> list[CropObservationResponse]:
    try:
        observations = list_user_crop_observations(
            db,
            current_user.id,
            crop_cycle_id,
            limit=limit,
            offset=offset,
        )
    except CropObservationServiceError:
        raise _unavailable() from None
    if observations is None:
        raise _crop_not_found()
    return [CropObservationResponse.model_validate(item) for item in observations]


@router.get(
    "/{observation_id}",
    response_model=CropObservationResponse,
    responses=ERROR_RESPONSES,
    summary="Get one manual observation for an owned crop cycle",
)
def get_owned_crop_observation(
    crop_cycle_id: CropId,
    observation_id: ObservationId,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> CropObservationResponse:
    try:
        observation = get_user_crop_observation(
            db,
            current_user.id,
            crop_cycle_id,
            observation_id,
        )
    except CropObservationServiceError:
        raise _unavailable() from None
    if observation is None:
        raise _observation_not_found()
    return CropObservationResponse.model_validate(observation)

````
<!-- SOURCE-END backend/app/api/v1/endpoints/crop_observations.py -->

### 8. `backend/app/api/v1/endpoints/crop_observation_corrections.py`

<!-- SOURCE-BEGIN backend/app/api/v1/endpoints/crop_observation_corrections.py -->
````python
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

````
<!-- SOURCE-END backend/app/api/v1/endpoints/crop_observation_corrections.py -->

### 9. `backend/alembic/versions/4c8e29b2a731_add_crop_cycle_archive_version.py`

<!-- SOURCE-BEGIN backend/alembic/versions/4c8e29b2a731_add_crop_cycle_archive_version.py -->
````python
"""add_crop_cycle_archive_version

Revision ID: 4c8e29b2a731
Revises: 91d6c2f47a10
Create Date: 2026-12-02 00:00:00.000000

"""
from typing import Sequence, Union

from alembic import op
import sqlalchemy as sa


revision: str = "4c8e29b2a731"
down_revision: Union[str, Sequence[str], None] = "91d6c2f47a10"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    """Add independent archive state and optimistic lifecycle versioning."""
    op.add_column(
        "crop_cycles",
        sa.Column("archived_at", sa.DateTime(timezone=True), nullable=True),
    )
    op.add_column(
        "crop_cycles",
        sa.Column(
            "version",
            sa.Integer(),
            server_default=sa.text("1"),
            nullable=False,
        ),
    )
    op.create_check_constraint(
        op.f("ck_crop_cycles_version_positive"),
        "crop_cycles",
        "version > 0",
    )
    # Owner queries reach CropCycle through farm_id, select one archive
    # partition, and retain the established created_at/id ordering.
    op.create_index(
        "ix_crop_cycles_farm_archive_order",
        "crop_cycles",
        ["farm_id", "archived_at", "created_at", "id"],
        unique=False,
    )


def downgrade() -> None:
    """Remove archive/version data; export it before any real downgrade."""
    op.drop_index("ix_crop_cycles_farm_archive_order", table_name="crop_cycles")
    op.drop_constraint(
        op.f("ck_crop_cycles_version_positive"),
        "crop_cycles",
        type_="check",
    )
    op.drop_column("crop_cycles", "version")
    op.drop_column("crop_cycles", "archived_at")

````
<!-- SOURCE-END backend/alembic/versions/4c8e29b2a731_add_crop_cycle_archive_version.py -->

### 10. `backend/tests/test_crop_cycle_api.py`

<!-- SOURCE-BEGIN backend/tests/test_crop_cycle_api.py -->
````python
from datetime import datetime, timedelta, timezone
import time

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import select
from sqlalchemy.orm import Session, sessionmaker

from app.core.security import create_access_token
from app.db.models import CropCycle, Farm, User


PASSWORD = "StrongTestPassword123!"


def _login(client: TestClient, email: str) -> str:
    response = client.post("/api/v1/auth/register", json={"name": "Farmer", "email": email, "password": PASSWORD})
    assert response.status_code == 201
    response = client.post("/api/v1/auth/login", json={"email": email, "password": PASSWORD})
    assert response.status_code == 200
    return response.json()["access_token"]


def _headers(token: str) -> dict[str, str]:
    return {"Authorization": f"Bearer {token}"}


def _farm(client: TestClient, token: str, name: str = "Farm") -> dict:
    response = client.post("/api/v1/farms", headers=_headers(token), json={"name": name})
    assert response.status_code == 201
    return response.json()


def _crop(client: TestClient, token: str, farm_id: int, **extra: object):
    payload = {"farm_id": farm_id, "crop_type": "Tomato", "planting_date": "2026-10-15", **extra}
    return client.post("/api/v1/crops", headers=_headers(token), json=payload)


def test_create_validates_and_persists_crop_cycle(client: TestClient, test_session_factory: sessionmaker[Session]) -> None:
    token = _login(client, "crop-create@example.com")
    farm = _farm(client, token)
    response = _crop(client, token, farm["id"], crop_type="  Tōmato  ", variety=" Roma ", expected_harvest_date="2026-12-20", plant_count=120, notes="North field")
    assert response.status_code == 201
    body = response.json()
    assert body["id"] > 0 and body["farm_id"] == farm["id"]
    assert body["crop_type"] == "Tōmato" and body["variety"] == "Roma"
    assert body["status"] == "planned" and body["plant_count"] == 120
    assert body["archived_at"] is None and body["version"] == 1
    assert body["planting_date"] == "2026-10-15" and body["expected_harvest_date"] == "2026-12-20"
    assert "user_id" not in body and "password_hash" not in body
    with test_session_factory() as db:
        persisted = db.get(CropCycle, body["id"])
        assert persisted and persisted.farm_id == farm["id"] and persisted.plant_count == 120


@pytest.mark.parametrize("payload", [
    {"crop_type": "   "}, {"crop_type": "x" * 129}, {"planting_date": "2026-02-30"},
    {"planting_date": "2026-10-15T00:00:00Z"}, {"expected_harvest_date": "2026-10-14"},
    {"status": "growing"}, {"plant_count": 0}, {"plant_count": -1}, {"plant_count": True},
    {"user_id": 44}, {"created_at": "2026-10-15T00:00:00Z"},
    {"archived_at": "2026-10-15T00:00:00Z"}, {"version": 2},
    {"notes": "x" * 10001},
])
def test_invalid_create_payloads_do_not_persist(client: TestClient, test_session_factory: sessionmaker[Session], payload: dict) -> None:
    token = _login(client, "crop-invalid@example.com")
    farm = _farm(client, token)
    response = _crop(client, token, farm["id"], **payload)
    assert response.status_code == 422
    with test_session_factory() as db:
        assert list(db.scalars(select(CropCycle))) == []


def test_create_hides_missing_and_foreign_farms(client: TestClient) -> None:
    owner = _login(client, "crop-owner@example.com")
    other = _login(client, "crop-other@example.com")
    farm = _farm(client, owner)
    foreign = _crop(client, other, farm["id"])
    missing = _crop(client, other, 999999)
    assert foreign.status_code == missing.status_code == 404
    assert foreign.json() == missing.json() == {"detail": "Farm not found."}


def test_list_filter_pagination_and_owner_isolation(client: TestClient) -> None:
    token_a = _login(client, "crop-list-a@example.com")
    token_b = _login(client, "crop-list-b@example.com")
    farm_a = _farm(client, token_a)
    farm_a2 = _farm(client, token_a, "Farm 2")
    farm_b = _farm(client, token_b)
    assert client.get("/api/v1/crops", headers=_headers(token_a)).json() == []
    ids = [_crop(client, token_a, farm_a["id"], status="active").json()["id"], _crop(client, token_a, farm_a2["id"]).json()["id"]]
    other_id = _crop(client, token_b, farm_b["id"]).json()["id"]
    listed = client.get("/api/v1/crops?limit=1", headers=_headers(token_a))
    assert listed.status_code == 200 and [c["id"] for c in listed.json()] == ids[:1]
    assert [c["id"] for c in client.get("/api/v1/crops?offset=1", headers=_headers(token_a)).json()] == ids[1:]
    assert [c["id"] for c in client.get(f"/api/v1/crops?farm_id={farm_a2['id']}", headers=_headers(token_a)).json()] == ids[1:]
    assert all(c["id"] != other_id for c in client.get("/api/v1/crops", headers=_headers(token_a)).json())
    assert client.get(f"/api/v1/crops?farm_id={farm_b['id']}", headers=_headers(token_a)).json() == {"detail": "Farm not found."}
    assert client.get("/api/v1/crops?farm_id=999999", headers=_headers(token_a)).status_code == 404
    for query in ("limit=0", "limit=101", "offset=-1", "farm_id=0"):
        assert client.get(f"/api/v1/crops?{query}", headers=_headers(token_a)).status_code == 422


def test_get_put_delete_ownership_and_full_replacement(client: TestClient, test_session_factory: sessionmaker[Session]) -> None:
    token_a = _login(client, "crop-crud-a@example.com")
    token_b = _login(client, "crop-crud-b@example.com")
    farm = _farm(client, token_a)
    crop = _crop(client, token_a, farm["id"], variety="Roma", plant_count=10, notes="Clear me").json()
    assert client.get(f"/api/v1/crops/{crop['id']}", headers=_headers(token_a)).status_code == 200
    foreign = client.get(f"/api/v1/crops/{crop['id']}", headers=_headers(token_b))
    missing = client.get("/api/v1/crops/999999", headers=_headers(token_a))
    assert foreign.status_code == missing.status_code == 404 and foreign.json() == missing.json()
    time.sleep(1.05)
    updated_response = client.put(f"/api/v1/crops/{crop['id']}", headers=_headers(token_a), json={"crop_type": "Tomato", "planting_date": "2026-10-16", "status": "active"})
    assert updated_response.status_code == 200
    updated = updated_response.json()
    assert updated["id"] == crop["id"] and updated["farm_id"] == farm["id"]
    assert updated["created_at"] == crop["created_at"] and updated["updated_at"] > crop["updated_at"]
    assert updated["variety"] is None and updated["plant_count"] is None and updated["notes"] is None
    assert updated["version"] == crop["version"] + 1
    assert client.put(f"/api/v1/crops/{crop['id']}", headers=_headers(token_a), json={"crop_type": "Moved", "planting_date": "2026-10-16", "status": "active", "farm_id": 2}).status_code == 422
    assert client.put(f"/api/v1/crops/{crop['id']}", headers=_headers(token_a), json={"crop_type": "Bad", "planting_date": "2026-10-16", "expected_harvest_date": "2026-01-01", "status": "active"}).status_code == 422
    assert client.put(f"/api/v1/crops/{crop['id']}", headers=_headers(token_b), json={"crop_type": "Stolen", "planting_date": "2026-10-16", "status": "active"}).status_code == 404
    assert client.delete(f"/api/v1/crops/{crop['id']}", headers=_headers(token_b)).status_code == 404
    deleted = client.delete(f"/api/v1/crops/{crop['id']}", headers=_headers(token_a))
    assert deleted.status_code == 204 and deleted.content == b""
    assert client.get(f"/api/v1/crops/{crop['id']}", headers=_headers(token_a)).status_code == 404
    assert client.get(f"/api/v1/farms/{farm['id']}", headers=_headers(token_a)).status_code == 200
    with test_session_factory() as db:
        assert db.get(CropCycle, crop["id"]) is None
        assert db.get(Farm, farm["id"]) is not None


@pytest.mark.parametrize("method,path,body", [
    ("post", "/api/v1/crops", {"farm_id": 1, "crop_type": "A", "planting_date": "2026-01-01"}),
    ("get", "/api/v1/crops", None), ("get", "/api/v1/crops/1", None),
    ("put", "/api/v1/crops/1", {"crop_type": "A", "planting_date": "2026-01-01", "status": "planned"}),
    ("delete", "/api/v1/crops/1", None),
])
def test_all_crop_routes_require_bearer_auth(client: TestClient, method: str, path: str, body: dict | None) -> None:
    response = client.request(method, path, json=body)
    assert response.status_code == 401
    assert response.headers["www-authenticate"] == "Bearer"


def test_crop_auth_rejects_malformed_expired_invalid_signature_inactive_and_deleted(client: TestClient, test_session_factory: sessionmaker[Session]) -> None:
    token = _login(client, "crop-auth@example.com")
    malformed = "not-a-jwt"
    expired = create_access_token(1, now=datetime.now(timezone.utc) - timedelta(minutes=31))
    bad_signature = create_access_token(1)[:-2] + "xx"
    with test_session_factory() as db:
        user = db.scalar(select(User).where(User.email == "crop-auth@example.com"))
        assert user
        inactive_id = user.id
        user.is_active = False
        db.commit()
    inactive = create_access_token(inactive_id)
    response = client.get("/api/v1/crops", headers=_headers(inactive))
    assert response.status_code == 401 and response.headers["www-authenticate"] == "Bearer"
    with test_session_factory() as db:
        user = db.get(User, inactive_id)
        assert user
        user.is_active = True
        db.commit()
        db.delete(user)
        db.commit()
    deleted = create_access_token(inactive_id)
    for candidate in (malformed, expired, bad_signature, deleted):
        response = client.get("/api/v1/crops", headers=_headers(candidate))
        assert response.status_code == 401 and response.headers["www-authenticate"] == "Bearer"


def test_crop_openapi_documents_secure_crud_and_safe_response(client: TestClient) -> None:
    schema = client.get("/openapi.json").json()
    paths = schema["paths"]
    assert set(paths["/api/v1/crops"]) >= {"post", "get"}
    assert set(paths["/api/v1/crops/{crop_cycle_id}"]) >= {"get", "put", "delete"}
    for path, method in (("/api/v1/crops", "post"), ("/api/v1/crops", "get"), ("/api/v1/crops/{crop_cycle_id}", "get"), ("/api/v1/crops/{crop_cycle_id}", "put"), ("/api/v1/crops/{crop_cycle_id}", "delete")):
        operation = paths[path][method]
        assert operation["security"] == [{"HTTPBearer": []}]
        assert {"401", "422"}.issubset(operation["responses"])
    assert "409" in paths["/api/v1/crops/{crop_cycle_id}"]["delete"]["responses"]
    assert "farm_id" not in schema["components"]["schemas"]["CropCycleUpdate"]["properties"]
    assert "password_hash" not in str(schema["components"]["schemas"]["CropCycleResponse"])

````
<!-- SOURCE-END backend/tests/test_crop_cycle_api.py -->

### 11. `backend/tests/test_crop_cycle_model.py`

<!-- SOURCE-BEGIN backend/tests/test_crop_cycle_model.py -->
````python
from datetime import date
import time

import pytest
from sqlalchemy import inspect, insert, select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session, sessionmaker

from app.db.models import CropCycle, Farm, RefreshToken, User


def _user(email: str) -> User:
    return User(
        name="Crop Model Test User",
        email=email,
        password_hash="tests-only-password-hash",
    )


def _cycle(**overrides: object) -> CropCycle:
    values: dict[str, object] = {
        "crop_type": "Tomato",
        "planting_date": date(2026, 11, 2),
    }
    values.update(overrides)
    return CropCycle(**values)  # type: ignore[arg-type]


def test_crop_cycle_persists_all_fields_and_generated_values(
    test_session_factory: sessionmaker[Session],
) -> None:
    with test_session_factory() as db:
        user = _user("crop-fields@example.com")
        farm = Farm(name="Unicode Farm")
        user.farms.append(farm)
        cycle = _cycle(
            crop_type="මිරිස්",
            variety="දේශීය",
            expected_harvest_date=date(2027, 1, 5),
            status="active",
            plant_count=40,
            notes=None,
        )
        farm.crop_cycles.append(cycle)
        db.add(user)
        db.commit()
        db.refresh(cycle)

        assert cycle.id > 0
        assert cycle.farm_id == farm.id
        assert cycle.crop_type == "මිරිස්"
        assert cycle.variety == "දේශීය"
        assert cycle.planting_date == date(2026, 11, 2)
        assert cycle.expected_harvest_date == date(2027, 1, 5)
        assert cycle.status == "active"
        assert cycle.plant_count == 40
        assert cycle.notes is None
        assert cycle.archived_at is None
        assert cycle.version == 1
        assert cycle.created_at is not None
        assert cycle.updated_at is not None


def test_status_defaults_to_planned_and_optional_fields_are_nullable(
    test_session_factory: sessionmaker[Session],
) -> None:
    with test_session_factory() as db:
        user = _user("crop-defaults@example.com")
        farm = Farm(name="Defaults Farm")
        cycle = _cycle()
        farm.crop_cycles.append(cycle)
        user.farms.append(farm)
        db.add(user)
        db.commit()
        db.refresh(cycle)

        assert cycle.status == "planned"
        assert cycle.variety is None
        assert cycle.expected_harvest_date is None
        assert cycle.plant_count is None
        assert cycle.notes is None


@pytest.mark.parametrize("missing_field", ["farm_id", "crop_type", "planting_date"])
def test_required_fields_are_enforced(
    test_session_factory: sessionmaker[Session],
    missing_field: str,
) -> None:
    with test_session_factory() as db:
        user = _user(f"missing-{missing_field}@example.com")
        farm = Farm(name="Required Farm")
        user.farms.append(farm)
        db.add(user)
        db.flush()
        values: dict[str, object] = {
            "farm_id": farm.id,
            "crop_type": "Rice",
            "planting_date": date(2026, 11, 2),
            "status": "planned",
        }
        values[missing_field] = None
        db.add(CropCycle(**values))  # type: ignore[arg-type]

        with pytest.raises(IntegrityError):
            db.commit()


def test_explicit_null_status_is_rejected(
    test_session_factory: sessionmaker[Session],
) -> None:
    with test_session_factory() as db:
        user = _user("missing-status@example.com")
        farm = Farm(name="Required Status Farm")
        user.farms.append(farm)
        db.add(user)
        db.flush()
        with pytest.raises(IntegrityError):
            db.execute(
                insert(CropCycle).values(
                    farm_id=farm.id,
                    crop_type="Rice",
                    planting_date=date(2026, 11, 2),
                    status=None,
                )
            )


@pytest.mark.parametrize("crop_type", ["", "   ", "\t\n"])
def test_blank_crop_type_is_rejected(
    test_session_factory: sessionmaker[Session], crop_type: str
) -> None:
    with pytest.raises(ValueError, match="Crop type must not be empty"):
        _cycle(crop_type=crop_type)


@pytest.mark.parametrize("status", ["planned", "active", "harvested", "cancelled"])
def test_valid_statuses_are_accepted(
    test_session_factory: sessionmaker[Session], status: str
) -> None:
    with test_session_factory() as db:
        user = _user(f"{status}@example.com")
        farm = Farm(name=f"{status} Farm")
        user.farms.append(farm)
        farm.crop_cycles.append(_cycle(status=status))
        db.add(user)
        db.commit()
        assert farm.crop_cycles[0].status == status


@pytest.mark.parametrize(
    ("values"),
    [
        {"status": "growing"},
        {"plant_count": 0},
        {"plant_count": -1},
        {"expected_harvest_date": date(2026, 11, 1)},
    ],
)
def test_database_constraints_reject_invalid_values(
    test_session_factory: sessionmaker[Session], values: dict[str, object]
) -> None:
    _assert_invalid_cycle(test_session_factory, **values)


def test_invalid_farm_id_is_rejected_and_rollback_recovers_session(
    test_session_factory: sessionmaker[Session],
) -> None:
    with test_session_factory() as db:
        db.add(_cycle(farm_id=2_147_483_647))
        with pytest.raises(IntegrityError):
            db.commit()
        db.rollback()

        user = _user("rollback-recovery@example.com")
        user.farms.append(Farm(name="Recovery Farm"))
        db.add(user)
        db.commit()
        assert db.scalar(select(Farm).where(Farm.name == "Recovery Farm")) is not None


def test_farm_supports_multiple_cycles_and_farms_remain_separate(
    test_session_factory: sessionmaker[Session],
) -> None:
    with test_session_factory() as db:
        user = _user("multiple-crops@example.com")
        first = Farm(name="First Farm")
        second = Farm(name="Second Farm")
        first.crop_cycles.extend([_cycle(crop_type="Tomato"), _cycle(crop_type="Rice")])
        second.crop_cycles.append(_cycle(crop_type="Potato"))
        user.farms.extend([first, second])
        db.add(user)
        db.commit()

        first_cycles = list(
            db.scalars(select(CropCycle).where(CropCycle.farm_id == first.id))
        )
        second_cycles = list(
            db.scalars(select(CropCycle).where(CropCycle.farm_id == second.id))
        )
        assert {cycle.crop_type for cycle in first_cycles} == {"Tomato", "Rice"}
        assert [cycle.crop_type for cycle in second_cycles] == ["Potato"]
        assert len({cycle.id for cycle in first_cycles + second_cycles}) == 3


def test_updated_at_changes_after_modification(
    test_session_factory: sessionmaker[Session],
) -> None:
    with test_session_factory() as db:
        user = _user("crop-update@example.com")
        farm = Farm(name="Update Farm")
        user.farms.append(farm)
        cycle = _cycle()
        farm.crop_cycles.append(cycle)
        db.add(user)
        db.commit()
        db.refresh(cycle)
        original = cycle.updated_at

        time.sleep(1.05)
        cycle.notes = "Updated"
        db.commit()
        db.refresh(cycle)
        assert cycle.updated_at > original


def test_existing_models_and_relationships_remain_mapped(
    test_session_factory: sessionmaker[Session],
) -> None:
    with test_session_factory() as db:
        user = _user("existing-mappings@example.com")
        farm = Farm(name="Existing Model Farm")
        user.farms.append(farm)
        db.add(user)
        db.commit()

        assert farm.owner is user
        assert user.farms == [farm]
        assert RefreshToken.__tablename__ == "refresh_tokens"


def test_crop_cycle_metadata_matches_expected_schema(
    test_session_factory: sessionmaker[Session],
) -> None:
    inspector = inspect(test_session_factory.kw["bind"])
    columns = {column["name"]: column for column in inspector.get_columns("crop_cycles")}
    checks = {constraint["name"] for constraint in inspector.get_check_constraints("crop_cycles")}
    indexes = {index["name"] for index in inspector.get_indexes("crop_cycles")}
    foreign_keys = inspector.get_foreign_keys("crop_cycles")

    assert set(columns) == {
        "id", "farm_id", "crop_type", "variety", "planting_date",
        "expected_harvest_date", "status", "plant_count", "notes",
        "archived_at", "version", "created_at", "updated_at",
    }
    assert columns["farm_id"]["nullable"] is False
    assert columns["crop_type"]["nullable"] is False
    assert columns["planting_date"]["nullable"] is False
    assert columns["status"]["nullable"] is False
    assert checks == {
        "ck_crop_cycles_crop_type_not_blank",
        "ck_crop_cycles_harvest_not_before_planting",
        "ck_crop_cycles_plant_count_positive",
        "ck_crop_cycles_status_valid",
        "ck_crop_cycles_version_positive",
    }
    assert "ix_crop_cycles_farm_id" in indexes
    assert "ix_crop_cycles_farm_archive_order" in indexes
    assert foreign_keys[0]["referred_table"] == "farms"
    assert foreign_keys[0]["options"]["ondelete"] == "RESTRICT"
    assert CropCycle.__table__.c.archived_at.type.timezone is True


def test_crop_cycle_version_must_be_positive(
    test_session_factory: sessionmaker[Session],
) -> None:
    _assert_invalid_cycle(test_session_factory, version=0)


def _assert_invalid_cycle(
    test_session_factory: sessionmaker[Session], **values: object
) -> None:
    with test_session_factory() as db:
        user = _user(f"invalid-{time.time_ns()}@example.com")
        farm = Farm(name="Invalid Cycle Farm")
        user.farms.append(farm)
        farm.crop_cycles.append(_cycle(**values))
        db.add(user)
        with pytest.raises(IntegrityError):
            db.commit()

````
<!-- SOURCE-END backend/tests/test_crop_cycle_model.py -->

### 12. `backend/tests/test_crop_cycle_archive_api.py`

<!-- SOURCE-BEGIN backend/tests/test_crop_cycle_archive_api.py -->
````python
from uuid import uuid4

from fastapi.testclient import TestClient
from sqlalchemy import func, select
from sqlalchemy.orm import Session, sessionmaker

from app.db.models import CropCycle, CropObservation, CropObservationCorrection


PASSWORD = "StrongTestPassword123!"


def _login(client: TestClient, email: str) -> str:
    assert client.post(
        "/api/v1/auth/register",
        json={"name": "Farmer", "email": email, "password": PASSWORD},
    ).status_code == 201
    response = client.post(
        "/api/v1/auth/login", json={"email": email, "password": PASSWORD}
    )
    assert response.status_code == 200
    return response.json()["access_token"]


def _headers(token: str) -> dict[str, str]:
    return {"Authorization": f"Bearer {token}"}


def _farm(client: TestClient, token: str, name: str = "Farm") -> int:
    response = client.post(
        "/api/v1/farms", headers=_headers(token), json={"name": name}
    )
    assert response.status_code == 201
    return response.json()["id"]


def _crop(
    client: TestClient,
    token: str,
    farm_id: int,
    *,
    crop_type: str = "Tomato",
    status: str = "planned",
) -> dict:
    response = client.post(
        "/api/v1/crops",
        headers=_headers(token),
        json={
            "farm_id": farm_id,
            "crop_type": crop_type,
            "planting_date": "2026-10-15",
            "status": status,
        },
    )
    assert response.status_code == 201
    return response.json()


def _archive(client: TestClient, token: str, crop_id: int, version: int):
    return client.put(
        f"/api/v1/crops/{crop_id}/archive",
        headers=_headers(token),
        json={"expected_version": version},
    )


def test_archive_restore_noops_stale_versions_and_status_preservation(
    client: TestClient,
) -> None:
    token = _login(client, "archive-lifecycle@example.com")
    crop = _crop(client, token, _farm(client, token), status="harvested")

    archived_response = _archive(client, token, crop["id"], 1)
    assert archived_response.status_code == 200
    archived = archived_response.json()
    assert archived["archived_at"] is not None
    assert archived["version"] == 2
    assert archived["status"] == "harvested"

    repeated = _archive(client, token, crop["id"], 2)
    assert repeated.status_code == 200
    assert repeated.json()["archived_at"] == archived["archived_at"]
    assert repeated.json()["version"] == 2
    assert _archive(client, token, crop["id"], 1).status_code == 409

    restored_response = client.request(
        "DELETE",
        f"/api/v1/crops/{crop['id']}/archive",
        headers=_headers(token),
        json={"expected_version": 2},
    )
    assert restored_response.status_code == 200
    restored = restored_response.json()
    assert restored["archived_at"] is None
    assert restored["version"] == 3
    assert restored["status"] == "harvested"

    repeated_restore = client.request(
        "DELETE",
        f"/api/v1/crops/{crop['id']}/archive",
        headers=_headers(token),
        json={"expected_version": 3},
    )
    assert repeated_restore.status_code == 200
    assert repeated_restore.json()["version"] == 3
    stale_restore = client.request(
        "DELETE",
        f"/api/v1/crops/{crop['id']}/archive",
        headers=_headers(token),
        json={"expected_version": 2},
    )
    assert stale_restore.status_code == 409


def test_archive_auth_ownership_not_found_and_validation(client: TestClient) -> None:
    owner = _login(client, "archive-owner@example.com")
    other = _login(client, "archive-other@example.com")
    crop = _crop(client, owner, _farm(client, owner))
    foreign = _archive(client, other, crop["id"], 1)
    missing = _archive(client, owner, 999999, 1)
    assert foreign.status_code == missing.status_code == 404
    assert foreign.json() == missing.json() == {"detail": "Crop not found."}
    assert _archive(client, "invalid", crop["id"], 1).status_code == 401

    for body in (
        {},
        {"expected_version": 0},
        {"expected_version": -1},
        {"expected_version": True},
        {"expected_version": 1.0},
        {"expected_version": "1"},
        {"expected_version": 1, "version": 1},
    ):
        assert client.put(
            f"/api/v1/crops/{crop['id']}/archive",
            headers=_headers(owner),
            json=body,
        ).status_code == 422
    assert client.put(
        "/api/v1/crops/0/archive",
        headers=_headers(owner),
        json={"expected_version": 1},
    ).status_code == 422


def test_archive_partition_filter_farm_pagination_order_and_isolation(
    client: TestClient,
) -> None:
    owner = _login(client, "archive-list-owner@example.com")
    other = _login(client, "archive-list-other@example.com")
    first_farm = _farm(client, owner, "First")
    second_farm = _farm(client, owner, "Second")
    other_farm = _farm(client, other, "Other")
    first = _crop(client, owner, first_farm, crop_type="First")
    second = _crop(client, owner, second_farm, crop_type="Second")
    foreign = _crop(client, other, other_farm, crop_type="Foreign")
    assert _archive(client, owner, first["id"], 1).status_code == 200
    assert _archive(client, other, foreign["id"], 1).status_code == 200

    assert [item["id"] for item in client.get(
        "/api/v1/crops", headers=_headers(owner)
    ).json()] == [second["id"]]
    assert [item["id"] for item in client.get(
        "/api/v1/crops?archived=false", headers=_headers(owner)
    ).json()] == [second["id"]]
    assert [item["id"] for item in client.get(
        "/api/v1/crops?archived=true", headers=_headers(owner)
    ).json()] == [first["id"]]
    assert client.get(
        f"/api/v1/crops?archived=true&farm_id={second_farm}",
        headers=_headers(owner),
    ).json() == []
    assert [item["id"] for item in client.get(
        f"/api/v1/crops?archived=true&farm_id={first_farm}&limit=1&offset=0",
        headers=_headers(owner),
    ).json()] == [first["id"]]
    assert client.get(
        "/api/v1/crops?archived=true&offset=1", headers=_headers(owner)
    ).json() == []
    assert client.get(
        "/api/v1/crops?archived=invalid", headers=_headers(owner)
    ).status_code == 422


def test_archived_crop_blocks_put_and_observation_without_side_effects(
    client: TestClient,
    test_session_factory: sessionmaker[Session],
) -> None:
    token = _login(client, "archive-mutations@example.com")
    crop = _crop(client, token, _farm(client, token), status="active")
    archived = _archive(client, token, crop["id"], 1).json()

    update = client.put(
        f"/api/v1/crops/{crop['id']}",
        headers=_headers(token),
        json={
            "crop_type": "Changed",
            "planting_date": "2026-10-15",
            "status": "cancelled",
        },
    )
    observation = client.post(
        f"/api/v1/crops/{crop['id']}/observations",
        headers=_headers(token),
        json={
            "observation_date": "2026-12-01",
            "category": "general",
            "notes": "Must not persist",
        },
    )
    assert update.status_code == observation.status_code == 409
    detail = client.get(
        f"/api/v1/crops/{crop['id']}", headers=_headers(token)
    )
    assert detail.status_code == 200
    assert detail.json()["crop_type"] == "Tomato"
    assert detail.json()["version"] == archived["version"]
    with test_session_factory() as db:
        assert db.scalar(select(func.count()).select_from(CropObservation)) == 0


def test_archived_correction_rejects_new_but_allows_identical_replay_and_reads(
    client: TestClient,
    test_session_factory: sessionmaker[Session],
) -> None:
    token = _login(client, "archive-correction@example.com")
    crop = _crop(client, token, _farm(client, token))
    observation_response = client.post(
        f"/api/v1/crops/{crop['id']}/observations",
        headers=_headers(token),
        json={
            "observation_date": "2026-12-01",
            "category": "general",
            "notes": "Original",
        },
    )
    assert observation_response.status_code == 201
    observation = observation_response.json()
    replay_key = str(uuid4())
    correction_body = {
        "supersedes_correction_id": None,
        "observation_date": "2026-12-01",
        "category": "growth",
        "notes": "Corrected",
        "reason": "Typo",
    }
    correction_url = (
        f"/api/v1/crops/{crop['id']}/observations/{observation['id']}/corrections"
    )
    created = client.post(
        correction_url,
        headers={**_headers(token), "Idempotency-Key": replay_key},
        json=correction_body,
    )
    assert created.status_code == 201
    assert _archive(client, token, crop["id"], 1).status_code == 200

    replay = client.post(
        correction_url,
        headers={**_headers(token), "Idempotency-Key": replay_key},
        json=correction_body,
    )
    assert replay.status_code == 201
    assert replay.json()["id"] == created.json()["id"]
    new_correction = client.post(
        correction_url,
        headers={**_headers(token), "Idempotency-Key": str(uuid4())},
        json={**correction_body, "supersedes_correction_id": created.json()["id"]},
    )
    assert new_correction.status_code == 409
    changed_replay = client.post(
        correction_url,
        headers={**_headers(token), "Idempotency-Key": replay_key},
        json={**correction_body, "notes": "Different"},
    )
    assert changed_replay.status_code == 409
    assert client.get(
        f"/api/v1/crops/{crop['id']}/observations/{observation['id']}",
        headers=_headers(token),
    ).status_code == 200
    history = client.get(correction_url, headers=_headers(token))
    assert history.status_code == 200
    assert [item["id"] for item in history.json()["corrections"]] == [
        created.json()["id"]
    ]
    with test_session_factory() as db:
        assert db.scalar(
            select(func.count()).select_from(CropObservationCorrection)
        ) == 1


def test_archive_preserves_existing_restrictive_delete_behavior(
    client: TestClient,
) -> None:
    token = _login(client, "archive-delete@example.com")
    farm_id = _farm(client, token)
    childless = _crop(client, token, farm_id, crop_type="Childless")
    assert _archive(client, token, childless["id"], 1).status_code == 200
    assert client.delete(
        f"/api/v1/crops/{childless['id']}", headers=_headers(token)
    ).status_code == 204

    protected = _crop(client, token, farm_id, crop_type="Protected")
    observation = client.post(
        f"/api/v1/crops/{protected['id']}/observations",
        headers=_headers(token),
        json={
            "observation_date": "2026-12-01",
            "category": "general",
            "notes": "History remains protected",
        },
    )
    assert observation.status_code == 201
    assert _archive(client, token, protected["id"], 1).status_code == 200
    assert client.delete(
        f"/api/v1/crops/{protected['id']}", headers=_headers(token)
    ).status_code == 409
    assert client.get(
        f"/api/v1/crops/{protected['id']}", headers=_headers(token)
    ).status_code == 200
    assert client.get(
        f"/api/v1/crops/{protected['id']}/observations/{observation.json()['id']}",
        headers=_headers(token),
    ).status_code == 200


def test_archive_openapi_documents_delete_body_and_security(client: TestClient) -> None:
    schema = client.get("/openapi.json").json()
    path = schema["paths"]["/api/v1/crops/{crop_cycle_id}/archive"]
    for method in ("put", "delete"):
        operation = path[method]
        assert operation["security"] == [{"HTTPBearer": []}]
        assert "requestBody" in operation
        assert {"200", "401", "404", "409", "422"}.issubset(
            operation["responses"]
        )
    request_properties = schema["components"]["schemas"][
        "CropCycleArchiveRequest"
    ]["properties"]
    assert set(request_properties) == {"expected_version"}

````
<!-- SOURCE-END backend/tests/test_crop_cycle_archive_api.py -->

### 13. `backend/tests/test_crop_cycle_archive_migration.py`

<!-- SOURCE-BEGIN backend/tests/test_crop_cycle_archive_migration.py -->
````python
from importlib.util import module_from_spec, spec_from_file_location
from pathlib import Path

from app.db.models import CropCycle, CropObservation, CropObservationCorrection


def test_archive_migration_follows_correction_head_and_metadata_is_additive() -> None:
    migration_path = (
        Path(__file__).resolve().parents[1]
        / "alembic"
        / "versions"
        / "4c8e29b2a731_add_crop_cycle_archive_version.py"
    )
    spec = spec_from_file_location("archive_migration", migration_path)
    assert spec is not None and spec.loader is not None
    migration = module_from_spec(spec)
    spec.loader.exec_module(migration)

    assert migration.revision == "4c8e29b2a731"
    assert migration.down_revision == "91d6c2f47a10"
    assert CropCycle.__table__.c.archived_at.nullable is True
    assert CropCycle.__table__.c.archived_at.type.timezone is True
    assert CropCycle.__table__.c.version.nullable is False
    assert CropCycle.__table__.c.version.server_default.arg == "1"
    assert CropObservation.__tablename__ == "crop_observations"
    assert CropObservationCorrection.__tablename__ == "crop_observation_corrections"

````
<!-- SOURCE-END backend/tests/test_crop_cycle_archive_migration.py -->

### 14. `backend/tests/test_crop_cycle_archive_migration_postgres.py`

<!-- SOURCE-BEGIN backend/tests/test_crop_cycle_archive_migration_postgres.py -->
````python
"""Opt-in Step 29B2 Alembic round trip on a verified disposable database."""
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


def test_disposable_postgres_archive_upgrade_downgrade_reupgrade() -> None:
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

    alembic("upgrade", "91d6c2f47a10")
    engine = create_engine(database_url)
    try:
        before = {item["name"] for item in inspect(engine).get_columns("crop_cycles")}
        assert {"archived_at", "version"}.isdisjoint(before)
        alembic("upgrade", "head")
        after = {item["name"] for item in inspect(engine).get_columns("crop_cycles")}
        assert {"archived_at", "version"}.issubset(after)
        alembic("downgrade", "91d6c2f47a10")
        downgraded = {
            item["name"] for item in inspect(engine).get_columns("crop_cycles")
        }
        assert downgraded == before
        alembic("upgrade", "head")
        assert {"archived_at", "version"}.issubset(
            item["name"] for item in inspect(engine).get_columns("crop_cycles")
        )
    finally:
        engine.dispose()

````
<!-- SOURCE-END backend/tests/test_crop_cycle_archive_migration_postgres.py -->

### 15. `backend/tests/test_crop_cycle_archive_postgres_integration.py`

<!-- SOURCE-BEGIN backend/tests/test_crop_cycle_archive_postgres_integration.py -->
````python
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

````
<!-- SOURCE-END backend/tests/test_crop_cycle_archive_postgres_integration.py -->

### 16. `backend/tests/test_crop_cycle_archive_service.py`

<!-- SOURCE-BEGIN backend/tests/test_crop_cycle_archive_service.py -->
````python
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

````
<!-- SOURCE-END backend/tests/test_crop_cycle_archive_service.py -->

### 17. `docs/phase6-step29b2-crop-cycle-archive-backend.md`

<!-- SOURCE-BEGIN docs/phase6-step29b2-crop-cycle-archive-backend.md -->
````markdown
# Phase 6 Step 29B2 — CropCycle Archive Backend

Date: 2026-12-02

## Scope and approved decisions

Execution of Step 29B2 records owner approval of D4–D6:

- archive state is the nullable, server-controlled `CropCycle.archived_at` value and is independent of the existing status;
- unarchived cycles are the default collection and archived cycles require `archived=true` or a direct owned detail read;
- archived cycles and history remain readable, while ordinary CropCycle replacement, new Observations, and new Corrections are blocked until restore.

This step does not add erasure, retention expiry, automatic archiving, Flutter archive UI, or correction UI.

## Data model and rollout

Migration `4c8e29b2a731` follows `91d6c2f47a10` and only adds:

- nullable `crop_cycles.archived_at TIMESTAMP WITH TIME ZONE`;
- non-null `crop_cycles.version INTEGER DEFAULT 1`;
- `version > 0` check constraint;
- `ix_crop_cycles_farm_archive_order` over `(farm_id, archived_at, created_at, id)`.

The index matches the owner-to-farm join, optional farm restriction, archive partition, and established collection ordering. Existing rows remain unarchived and receive version 1. Existing status, Observation, and Correction data is untouched.

Safe rollout order is application-compatible migration first, then the Step 29B2 application. A downgrade drops archive/version data and therefore loses archive timestamps and version history; export that state before any real downgrade. No migration was applied to the user database in this implementation session.

## API contracts

All CropCycle responses add:

- `archived_at`: nullable timestamp;
- `version`: positive integer.

Create and ordinary update schemas still forbid extra fields, so clients cannot set either server-controlled value.

### Archive

`PUT /api/v1/crops/{crop_cycle_id}/archive`

Request body: `{"expected_version": 1}`.

The service resolves and locks the owned CropCycle. A stale version returns sanitized 409. An unarchived cycle receives the database server time and one version increment. A request that already has the requested state and current version returns 200 without changing timestamp or version.

### Restore

`DELETE /api/v1/crops/{crop_cycle_id}/archive`

Request body: `{"expected_version": 2}`.

The same ownership, lock, strict positive integer, stale-version, and no-op rules apply. A real restore clears `archived_at` and increments version once. OpenAPI includes the DELETE request body.

### Collection

`GET /api/v1/crops` now accepts `archived=false|true`, defaulting to false. Filtering is applied inside the owner-scoped SQL query before ordering, offset, and limit. `farm_id` ownership validation is unchanged. Direct owned detail reads include either state.

## Version policy

- Create begins at version 1.
- Every successful ordinary unarchived PUT increments once. Ordinary PUT intentionally remains last-writer-wins and does not require `expected_version` in this compatibility step.
- A state-changing archive or restore increments once under the row lock.
- Current-version lifecycle no-ops do not increment.
- Stale or rejected operations never increment.

Making ordinary PUT conditional on a client version is a separate future API decision.

## Archived mutation enforcement

Ordinary CropCycle PUT, Observation POST, and genuinely new Correction POST all lock the owned CropCycle before checking `archived_at`. They return sanitized 409 and roll back without inserting or changing data when archived.

Correction lock order remains:

1. owned CropCycle;
2. base Observation;
3. current Correction tail.

An identical, already-committed idempotency replay is resolved after ownership and base-observation locks but before the archive rejection. It returns the original 201 representation because it performs no new mutation. A changed-body reuse remains a 409 and cannot bypass archive protection.

## Concurrency reasoning

Archive, restore, CropCycle PUT, Observation creation, and Correction creation all acquire the owned CropCycle row first. PostgreSQL therefore serializes them at the same boundary:

- a child mutation that commits before archive remains valid history;
- after archive wins the parent lock, later Observation and Correction creation sees the archived state and cannot commit;
- two lifecycle calls serialize, and the second call either supplies the new current version for a no-op or receives 409 as stale;
- restore-versus-archive and update-versus-archive cannot partially update state;
- subordinate locks are acquired only after the parent, preventing a new lock-order inversion.

SQLite tests cover contracts and rollback behavior, not PostgreSQL lock correctness. Dedicated PostgreSQL tests are opt-in and require an independently verified disposable database.

## Ownership, errors, and deletion

Bearer authentication and the Farm ownership join remain the authorization boundary. Foreign and missing crop IDs both produce the same 404. Invalid IDs/bodies produce 422; stale lifecycle versions and archived writes produce 409; unexpected persistence failures produce sanitized 500 responses.

The existing restrictive foreign keys and ordinary DELETE endpoint are unchanged. Childless archived CropCycles can still be deleted. Any CropCycle containing Observations, archived or not, remains protected by 409. Archive and restore never modify historical content.

## Source inventory

Modified production source:

- `backend/app/db/models/crop_cycle.py`
- `backend/app/schemas/crop_cycle.py`
- `backend/app/services/crop_cycle_service.py`
- `backend/app/services/crop_observation_service.py`
- `backend/app/services/crop_observation_correction_service.py`
- `backend/app/api/v1/endpoints/crops.py`
- `backend/app/api/v1/endpoints/crop_observations.py`
- `backend/app/api/v1/endpoints/crop_observation_corrections.py`

New migration and tests:

- `backend/alembic/versions/4c8e29b2a731_add_crop_cycle_archive_version.py`
- `backend/tests/test_crop_cycle_archive_api.py`
- `backend/tests/test_crop_cycle_archive_migration.py`
- `backend/tests/test_crop_cycle_archive_migration_postgres.py`
- `backend/tests/test_crop_cycle_archive_postgres_integration.py`

Updated compatibility assertions:

- `backend/tests/test_crop_cycle_api.py`
- `backend/tests/test_crop_cycle_model.py`

These paths are the complete authoritative implementation source; the review evidence records exact verification and Git state without duplicating source blocks that can drift from the files.

## Compatibility assessment

The Flutter `CropCycle.fromJson` implementation checks that its existing required keys are present but does not reject unknown keys. It therefore tolerates additive `archived_at` and `version` response fields. Its create/update encoders do not send those fields. No Flutter production file was changed.

The current Flutter collection service does not request `archived=true` and no Archive UI exists yet. Consequently, after a CropCycle is archived it disappears from the current My Crop Cycles collection until it is restored through the backend or a later Flutter Archive UI is implemented. Direct backend reads and historical Observation/Correction reads remain available.

## Verification

Focused API/model/Observation/Correction run: 121 passed, exit 0.

Focused archive/migration run: 7 passed, 2 skipped, exit 0. The skips require explicit disposable PostgreSQL flags.

Final complete backend regression: 390 passed, 9 skipped, one existing Starlette/httpx deprecation warning, exit 0.

`compileall`, `alembic heads`, and PostgreSQL offline `alembic upgrade head --sql` all exited 0. Offline SQL showed head `4c8e29b2a731`, timezone-aware archive DDL, default version 1, the positive check, and the composite index.

PostgreSQL runtime tests were not executed because disposable-database opt-in flags were absent. No user database or record was mutated.

````
<!-- SOURCE-END docs/phase6-step29b2-crop-cycle-archive-backend.md -->

## 11. Exact Step 29B2 range inventory and audit changes

The committed `7834916..3a8e6da` range contains the 16 implementation/migration/test/documentation files embedded above plus the original `AgroCrew-Step-29B2-CropCycle-Archive-Backend-Review-Evidence.md`. The original evidence is preserved unchanged and is not self-duplicated here. This audit adds only:

- `backend/tests/test_crop_cycle_archive_service.py`;
- this evidence document;
- the transitional Flutter collection note in `docs/phase6-step29b2-crop-cycle-archive-backend.md`.

Pre-existing README, handover, Step 29B1, Step 29A, and historical evidence changes are unrelated and preserved.

## 12. Exact commands and exit codes

- Initial and final `git rev-parse HEAD`, `git status --short`, `git diff --check`, `git diff --stat`, and `git ls-files --others --exclude-standard`: exit 0. HEAD remained `3a8e6da22573fe97934ef135e81a989ee526f1f7`.
- Focused pytest command covering archive service/API/migration, CropCycle, Observation, and Correction tests: exit 0; 135 passed.
- Full `python -m pytest -q -rs`: exit 0; 394 passed, 9 skipped, one existing warning.
- `python -m compileall -q app tests`: exit 0.
- `python -m alembic heads`: exit 0; `4c8e29b2a731 (head)`.
- Offline PostgreSQL `python -m alembic upgrade head --sql`: exit 0; no connection or migration application.
- Snapshot comparison script: exit 0; 17 embedded, 17 passed, 0 failed.

## 13. Final working-tree status

No staging, commit, push, reset, restore, deletion, Docker startup, database startup, or migration application occurred. The final tracked audit edit is the two-line Flutter transition note in the Step 29B2 implementation document. The new audit test and this evidence document are untracked. All unrelated pre-existing tracked and untracked files remain present.

No manual project actions are required. User-directed manual testing remains postponed.


