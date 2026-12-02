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
