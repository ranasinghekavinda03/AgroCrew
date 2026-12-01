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
