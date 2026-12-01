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
