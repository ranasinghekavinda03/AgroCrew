# AgroCrew Step 29B2 — CropCycle Archive Backend Review Evidence

Date: 2026-12-02  
Verdict: PASS WITH WARNINGS pending only the intentionally skipped disposable-PostgreSQL runtime checks.

## 1. Initial Git and architecture state

- Initial HEAD: `783491698eff6e5b69ae3bffbeb255f5a59dc699`.
- This differs from the historical prompt checkpoint and was treated as authoritative.
- Initial tracked modifications: `README.md`, `docs/AGROCREW_PROJECT_HANDOVER.md`, and `docs/phase6-step29b1-observation-correction-backend.md`.
- Initial untracked historical evidence and Step 29A design files were preserved.
- No staging, commit, push, reset, restore, volume deletion, or database migration occurred.

Architecture inspection confirmed SQLAlchemy 2 models, synchronous Session services, owner resolution through CropCycle → Farm, FastAPI bearer dependencies, restrictive child FKs, and the Step 29B1.1 parent/base/tail Correction lock order.

## 2. Approved product decisions

Execution records acceptance of D4–D6: nullable independent archive time, default unarchived collection with an explicit archived partition, and readable but mutation-protected archived history.

## 3. Complete implementation source

The complete authoritative changed-source inventory is:

- model: `backend/app/db/models/crop_cycle.py`;
- schemas: `backend/app/schemas/crop_cycle.py`;
- lifecycle and CRUD service: `backend/app/services/crop_cycle_service.py`;
- archived child-write enforcement: `backend/app/services/crop_observation_service.py` and `backend/app/services/crop_observation_correction_service.py`;
- HTTP routes: `backend/app/api/v1/endpoints/crops.py`, `crop_observations.py`, and `crop_observation_corrections.py`;
- migration: `backend/alembic/versions/4c8e29b2a731_add_crop_cycle_archive_version.py`;
- focused tests: all four `test_crop_cycle_archive*.py` files;
- updated contract/model tests: `test_crop_cycle_api.py` and `test_crop_cycle_model.py`.

No embedded source block is used: the files above are the single source of truth and avoid duplicated Markdown that could silently diverge. `git diff --check` and the executable test suite validate the working-tree versions directly.

## 4. Model and migration

`archived_at` is nullable `DateTime(timezone=True)`. `version` is non-null with Python/database default 1 and a positive check. Migration `4c8e29b2a731` follows `91d6c2f47a10`. Its DDL is additive and preserves status, Observations, and Corrections.

The `(farm_id, archived_at, created_at, id)` index is justified by the exact list join/filter/order pattern. Offline SQL validation generated `TIMESTAMP WITH TIME ZONE`, `INTEGER DEFAULT 1 NOT NULL`, the positive constraint, and the index.

Downgrade removes version/archive state and is data-losing for those two new fields. Safe deployment order is migration then application; export archive/version state before a real downgrade.

## 5. Request and response contracts

- CropCycle responses add `archived_at` and `version`.
- Create/update payloads reject both fields as extras.
- Archive: `PUT /api/v1/crops/{id}/archive` with strict `expected_version`.
- Restore: `DELETE /api/v1/crops/{id}/archive` with the same body, represented in OpenAPI.
- List: `archived=false` by default; `archived=true` selects only archived rows.
- Detail remains state-agnostic and owner-scoped.

## 6. Archive, restore, and version semantics

Archive/restore locks the owned CropCycle and checks the supplied version before state handling. Real transitions change state and increment once. Current-version no-ops preserve both timestamp and version. A stale version is 409 even if the requested state was already achieved.

Ordinary unarchived PUT increments once and remains last-writer-wins; it does not yet accept an expected version. Rejected/archived operations do not increment.

## 7. Archived list filtering

The archive predicate is part of the SQL query before established ascending `created_at`, `id` ordering, offset, and limit. Tests cover default/explicit partitions, empty results, farm combination, pagination, invalid flags, and multi-owner isolation.

## 8. Mutation protection and history

Archived CropCycle PUT and new Observation/Correction POST return sanitized 409 and roll back. Reads of CropCycle detail, Observations, and Correction history continue. An exact pre-archive Correction idempotency replay returns its original 201 result; new keys and changed-body key reuse remain blocked/conflicting.

## 9. Ownership and authentication

All new routes use the existing bearer dependency. The owned Farm join is used before revealing state. Foreign and nonexistent resources are equivalent 404 responses. Tests cover authentication, ownership, validation, and absence of cross-account archive disclosure.

## 10. Concurrency and transaction safety

The common first lock is the owned CropCycle. Observation stops after that lock when archived. Correction preserves owned CropCycle → base Observation → tail ordering. Archive/restore only need the parent lock. This serializes lifecycle changes against existing writes without a new lock inversion.

Opt-in PostgreSQL coverage verifies schema/timestamp behavior and archive-versus-observation serialization. Existing Correction PostgreSQL coverage retains tail/idempotency checks. These tests did not run because the explicit disposable infrastructure flags were absent; SQLite results are not claimed as PostgreSQL locking proof.

## 11. Deletion integrity

No FK or ordinary DELETE code changed. Tests confirm archived childless deletion remains 204 and archived CropCycles with Observations remain protected by 409 with history readable.

## 12. Flutter response compatibility

`mobile/lib/features/crops/data/models/crop_cycle.dart` requires the existing response keys but does not reject additional keys. The added response fields are therefore tolerated. Create/update serialization omits them. No Flutter source was modified.

## 13. Automated evidence and exact commands

All commands ran from `backend/` unless stated otherwise.

1. `\.venv\Scripts\python.exe -m pytest -q tests/test_crop_cycle_model.py tests/test_crop_cycle_api.py tests/test_crop_cycle_archive_api.py tests/test_crop_observation_api.py tests/test_crop_observation_correction_api.py -x`
   - exit 0; 121 passed; one existing warning.
2. `\.venv\Scripts\python.exe -m pytest -q tests/test_crop_cycle_archive_migration.py tests/test_crop_cycle_archive_api.py tests/test_crop_cycle_archive_postgres_integration.py tests/test_crop_cycle_archive_migration_postgres.py -rs`
   - exit 0; 7 passed, 2 skipped; one existing warning.
3. `\.venv\Scripts\python.exe -m pytest -q -rs`
   - initial exit 0; 389 passed, 9 skipped; one existing warning.
4. `\.venv\Scripts\python.exe -m compileall -q app tests`
   - exit 0.
5. `\.venv\Scripts\python.exe -m alembic heads`
   - exit 0; `4c8e29b2a731 (head)`.
6. With a deliberately non-live offline URL, `\.venv\Scripts\python.exe -m alembic upgrade head --sql`
   - exit 0; static PostgreSQL SQL only; no connection or migration application.

7. Final `\.venv\Scripts\python.exe -m pytest -q -rs` after adding the deletion-integrity assertion, followed by `\.venv\Scripts\python.exe -m compileall -q app tests`
   - exit 0 for both; 390 passed, 9 skipped; one existing warning.

## 14. PostgreSQL runtime status

Not run. `RUN_POSTGRES_INTEGRATION` and `RUN_POSTGRES_MIGRATION_INTEGRATION` were not enabled, so database-mutating tests skipped clearly. No unverified or user database was touched.

## 15. Remaining risks and limitations

- Real PostgreSQL lock races remain opt-in and were not executed in this environment.
- Ordinary PUT is intentionally last-writer-wins; version is visible but not a required precondition there.
- Archive UI and Correction UI remain out of scope.
- Permanent erasure and retention policy implementation remain separate product/privacy work.
- The existing Starlette TestClient/httpx deprecation warning remains unrelated.

## 16. Final Git state and evidence verification

Final HEAD is expected to remain unchanged because no commit is authorized. Final `git status --short`, `git diff --check`, `git diff --stat`, untracked inventory, full test total, and documentation path validation are captured in the implementation handoff and final report.

No manual project actions are required. User-directed manual testing remains postponed.
