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
