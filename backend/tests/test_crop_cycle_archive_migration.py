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
