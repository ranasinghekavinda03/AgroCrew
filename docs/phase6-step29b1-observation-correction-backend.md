# Phase 6, Step 29B1: Append-Only Observation Correction Backend

Date: 2026-12-01
Status: implemented backend foundation; archive and Flutter overlay not implemented

## Scope

Step 29B1 implements the approved Step 29A decisions D1, D2, D3, D10, and D11 as an additive FastAPI/SQLAlchemy backend. It preserves original observations and stores complete immutable correction snapshots. It does not implement CropCycle archive/restore, corrected overlays in existing Observation reads, Flutter support, deletion/erasure, or AI features.

## Persistence model

`crop_observation_corrections` contains:

- generated integer `id`;
- required `observation_id` with `ON DELETE RESTRICT`;
- nullable `supersedes_correction_id`;
- corrected `observation_date`, controlled `category`, required `notes`, and required `reason`;
- globally unique UUID `idempotency_key`;
- server-created timezone-aware `created_at`;
- no mutable `updated_at`.

Database invariants include category/nonblank checks, one first correction per Observation through a partial unique index, one successor per predecessor, a composite self-foreign key enforcing that predecessor and successor share the same base Observation, a self-reference check, and restrictive foreign keys. The history index is `(observation_id, created_at, id)`.

Alembic revision `91d6c2f47a10` follows `7c4f1e8a9b2d`. It creates only correction objects. Downgrade drops correction history and therefore requires export or explicit confirmation before any non-disposable use.

## Validation

`CropObservationCorrectionCreate` requires the explicit predecessor key, including `null` for the first correction. Dates accept only ASCII `YYYY-MM-DD`; category uses the existing six values; notes are trimmed, nonblank, and at most 10,000 Unicode code points; reason is trimmed, nonblank, and at most 2,000 code points; unknown fields are rejected.

The `Idempotency-Key` header is required and parsed as a canonical UUID. It is persisted but omitted from every normal response.

## Ownership, chain, and idempotency

Every operation uses the existing Bearer dependency and derives ownership through Observation → CropCycle → Farm → User. Missing and foreign parent/base resources share `404 {"detail":"Observation not found."}`. A predecessor outside the owned base chain returns a sanitized predecessor 404.

Create locks in this order:

1. owned CropCycle;
2. base Observation;
3. current latest correction.

The service checks idempotency after ownership and before predecessor staleness. An identical normalized replay returns the original correction with HTTP 201 and creates nothing. Reusing a key for different content or scope returns sanitized 409. A null predecessor is accepted only for an empty chain; a non-null predecessor must be the current latest correction. Authorized stale state returns 409 and is never silently rebased.

Database uniqueness is the final defense for concurrent requests. After an integrity conflict, the service rolls back before checking whether a concurrently committed row is the identical operation.

## API

### Create

`POST /api/v1/crops/{crop_cycle_id}/observations/{observation_id}/corrections`

- Required Bearer authentication.
- Required `Idempotency-Key: <UUID>`.
- Success: HTTP 201 for initial creation and identical replay.
- 404: owned base or visible predecessor not found.
- 409: stale chain or idempotency conflict.
- 422: path/header/body validation.
- 500: sanitized service failure.

### History

`GET /api/v1/crops/{crop_cycle_id}/observations/{observation_id}/corrections`

- `limit` 1–100, default 100; `offset` at least zero.
- `original` always contains the unchanged base Observation.
- `corrections` is the requested page ordered by `created_at ASC, id ASC`.
- `latest` is resolved independently of the requested page and clearly reports `source` and nullable `correction_id`.
- `idempotency_key` is never returned.

## Backward compatibility

Existing Observation POST/list/detail routes, shapes, field meanings, statuses, timeline order, and pagination are unchanged. Existing list/detail responses continue to show original Observation values even after corrections exist. Correction overlays and indicators require a later coordinated backend/Flutter step. Correction rows do not appear as duplicate timeline Observations and do not increase the base Observation count.

Farm and CropCycle APIs are unchanged except that the existing CORS header allowlist now permits the new `Idempotency-Key` request header. Existing restrictive CropCycle deletion remains intact.

## Verification

- Focused correction plus existing Observation suite: 176 passed.
- Full backend suite: 375 passed, 7 skipped, one existing Starlette TestClient deprecation warning.
- Python compilation: passed.
- Alembic head/history: passed; `91d6c2f47a10` is head.
- PostgreSQL offline upgrade/downgrade SQL: passed.
- Real PostgreSQL correction concurrency and migration round trip: skipped because no verified disposable database was configured.

The two new opt-in PostgreSQL modules cover production constraints/locks/concurrent idempotency and a separate disposable migration upgrade/downgrade/re-upgrade. They remain gated by explicit environment variables.

## Known limitations

- Existing Observation reads intentionally do not resolve latest corrections yet.
- Offset pagination is not snapshot-consistent during concurrent inserts.
- SQLite unit tests exercise constraints and transactions but cannot prove PostgreSQL row-lock behavior.
- Database checks use the project convention `length(trim(...)) > 0`; strict Pydantic normalization rejects broader whitespace-only API input.
- Archive/restore, permanent erasure, Flutter correction UI, Android, Chrome correction integration, and live PostgreSQL acceptance remain out of scope.
