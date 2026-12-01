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
