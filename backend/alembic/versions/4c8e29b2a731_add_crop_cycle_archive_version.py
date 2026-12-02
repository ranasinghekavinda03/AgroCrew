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
