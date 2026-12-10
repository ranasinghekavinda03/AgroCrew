# AgroCrew Step 30A - Strict CropCycle Date Contract Hardening Report

Date: 2026-12-10

Branch and audited HEAD: `main`, `cd94ece301cd5549beb81ce7fcb2a1ff00c2a7b7`

Scope: `BUG-29F-01`, CropCycle Create/ordinary PUT date request validation only.

## 1. Executive Summary

Step 30A fixes the confirmed Medium API-contract defect that allowed ten-character ISO week dates such as `2026-W50-4` for CropCycle request dates. The shared Create/Update validator now requires a full-string match against compiled ASCII `[0-9]{4}-[0-9]{2}-[0-9]{2}` before `date.fromisoformat` verifies the Gregorian calendar date.

The fix is backward compatible for valid calendar strings and intentionally supported Python `date` objects. It does not change response serialization, stored SQL dates, timezones, services, routes, models, migrations, archive/version behavior, Observation/Correction contracts, or Flutter source.

## 2. Initial Repository State

The actual starting state was `main` at `cd94ece301cd5549beb81ce7fcb2a1ff00c2a7b7`, not the older HEAD in the request. The working tree already contained four deleted historical evidence files, three modified Markdown files, and eleven untracked Markdown reports/documents. There were no staged changes. All pre-existing state was preserved.

## 3. Confirmed Step 29F Date Defect

`CropCycleCreate` and `CropCycleUpdate` both inherit `CropCycleFields`. Its before-validator accepted any ten-character string that `date.fromisoformat` accepted. Python accepts `2026-W50-4` and returns `date(2026, 12, 10)`, so the public POST and PUT request models silently changed the caller's representation instead of rejecting it.

## 4. Before-Fix Reproduction Results

A new focused regression module was added before production code changed and run against the vulnerable source:

```text
8 failed, 88 passed, 1 warning; exit 1
```

The four schema failures showed Create/Update accepting the week date for both fields. The four API failures showed POST returning 201 and PUT returning 200 for both fields instead of 422. The original value was normalized to `2026-12-10`.

Exact failing test groups:

- `test_request_schemas_reject_non_calendar_date_strings`
- `test_post_rejects_week_dates_without_inserting_crop_cycle`
- `test_put_rejects_week_dates_without_mutating_or_incrementing_version`

## 5. Root Cause Analysis

The old guard checked only `len(value) == 10`. ISO week date `YYYY-Www-D` is also ten characters, and `date.fromisoformat` intentionally supports it. Length validation therefore did not define the approved wire format.

## 6. Strict Date Validation Design

The shared request validator now uses one compiled expression:

```python
ASCII_CALENDAR_DATE_PATTERN = re.compile(r"[0-9]{4}-[0-9]{2}-[0-9]{2}")
```

`fullmatch` enforces the entire string and `[0-9]` excludes Unicode digit lookalikes. Only after the representation matches does `date.fromisoformat` verify leap years, month ranges, and day ranges. Inputs are not trimmed.

## 7. Planting Date Contract

`planting_date` remains required. It accepts exact valid ASCII calendar strings and genuine non-datetime Python `date` objects. It rejects null, booleans, numbers, containers, Python `datetime`, week/ordinal/compact forms, unpadded components, whitespace, timezone/datetime suffixes, Unicode digits, and impossible dates.

## 8. Expected Harvest Date Contract

`expected_harvest_date` remains optional and nullable. A non-null value follows the same strict representation/calendar contract. The existing rule that harvest cannot precede planting remains unchanged.

## 9. Pydantic and ORM Compatibility

The hardened validator lives only on `CropCycleFields`, shared by Create and Update. It preserves genuine Python `date` values for intentional internal model construction and rejects Python `datetime` values. `CropCycleResponse` is a separate `from_attributes=True` model and remains unchanged, so SQLAlchemy `date` attributes continue to serialize as `YYYY-MM-DD` without timezone conversion.

## 10. Production Source Changes

Only `backend/app/schemas/crop_cycle.py` changed in production source:

- import `re`;
- compile the ASCII calendar pattern once;
- replace the length-only check with `fullmatch`;
- retain real-calendar validation and the existing public error message.

No route, service, ORM model, migration, or error-response structure changed.

## 11. Schema Unit Regression Tests

The focused module covers both request classes and both date fields across:

- valid ordinary, leap-day, future, and internal `date` values;
- invalid week, compact, ordinal, unpadded, datetime/timezone, whitespace, and Unicode-digit strings;
- invalid calendar dates and incompatible types;
- required planting/null behavior and optional harvest/null behavior;
- Python `datetime` rejection;
- ORM-style response validation and JSON date-only serialization.

## 12. CropCycle POST API Tests

Authenticated POST tests prove invalid week dates in either field return 422, expose no raw `input`, and insert zero CropCycles. Valid POST retains 201, ownership, version 1, and date-only response values.

## 13. CropCycle PUT API Tests

Authenticated ordinary PUT tests prove invalid week dates in either field return 422 and leave the complete authoritative CropCycle unchanged. Valid PUT retains 200, full-replacement semantics, date-only responses, and the existing version increment.

## 14. Validation Rejection and No-Mutation Guarantees

After invalid POST the CropCycle count remains zero. After invalid PUT the original crop type, dates, version, and unarchived state remain unchanged. Pydantic rejects the body before service/database mutation. Sanitized validation responses do not include raw request input.

## 15. Ownership and Authentication Compatibility

Valid request bodies preserve foreign/missing CropCycle 404 equivalence. Existing Bearer authentication and Farm ownership behavior are unchanged and pass the full suite.

## 16. Archive and Versioning Compatibility

An archived CropCycle still rejects an ordinary PUT with valid dates as 409, and its version remains stable. Archive/restore endpoints do not accept CropCycle date fields and were not changed.

## 17. Observation and Correction Compatibility

Observation and Correction validators already used strict ASCII full matching and were not modified. Relevant CropCycle/Observation/Correction/Archive backend regressions passed `336 passed, 7 skipped`; the full backend suite also passed.

## 18. Files Created or Modified

- Modified: `backend/app/schemas/crop_cycle.py`
- Added: `backend/tests/test_crop_cycle_date_contract.py`
- Added: `docs/phase7-step30a-strict-crop-cycle-date-contract.md`
- Added: `AgroCrew-Step-30A-Strict-CropCycle-Date-Contract-Review-Evidence.md`

README, handover, Flutter, migrations, services, routes, models, infrastructure, and secrets were not changed.

## 19. Focused Backend Test Results

After the fix:

```text
96 passed, 1 existing warning in 1.25s; exit 0
```

Relevant lifecycle/history regression:

```text
336 passed, 7 skipped, 156 deselected, 1 existing warning in 17.50s; exit 0
```

## 20. Full Backend Regression Results

```text
490 passed, 9 skipped, 1 existing warning in 29.93s; exit 0
```

The increase from 394 to 490 passing tests is exactly the 96 new focused cases. The warning remains the existing Starlette TestClient/httpx deprecation.

## 21. Optional Flutter Verification

No Flutter source changed. The optional CropCycle model/service/archive smoke command passed `194 tests`, exit 0.

## 22. Exact Commands and Exit Codes

```powershell
# Before fix
.\.venv\Scripts\python.exe -m pytest -q -rs tests\test_crop_cycle_date_contract.py
# exit 1: 8 failed, 88 passed

# After fix
.\.venv\Scripts\python.exe -m pytest -q -rs tests\test_crop_cycle_date_contract.py
# exit 0: 96 passed

.\.venv\Scripts\python.exe -m pytest -q -rs -k "crop_cycle or crop_observation"
# exit 0: 336 passed, 7 skipped, 156 deselected

.\.venv\Scripts\python.exe -m pytest -q -rs
# exit 0: 490 passed, 9 skipped

.\.venv\Scripts\python.exe -m compileall -q app tests
# exit 0

.\.venv\Scripts\python.exe -m alembic heads
# exit 0: 4c8e29b2a731 (head)

flutter test --no-pub test/crop_cycle_model_test.dart test/crop_cycle_service_test.dart test/crop_cycle_archive_model_test.dart test/crop_cycle_archive_service_test.dart --reporter compact
# exit 0: 194 passed
```

## 23. Alembic and PostgreSQL Runtime Status

Alembic still has exactly one head: `4c8e29b2a731`. This validation-only fix needs no migration. PostgreSQL was not started or contacted, and no live migration or record mutation occurred.

## 24. Remaining Risks and Limitations

Real PostgreSQL, Android, fresh Chrome completion, and manual acceptance remain outside Step 30A and retain their Step 29F status. This fix validates new request representations; it does not rewrite historical SQL `DATE` values, which are already representation-independent dates.

## 25. Final Git State

HEAD remains `cd94ece301cd5549beb81ce7fcb2a1ff00c2a7b7` on `main`. Step 30A did not stage, commit, push, restore, reset, rebase, or delete anything. Pre-existing working-tree state remains preserved. The exact final inventory is recorded in the evidence report.

## 26. Complete Evidence Document Path

`AgroCrew-Step-30A-Strict-CropCycle-Date-Contract-Review-Evidence.md`

## 27. Manual Project Actions Required Now

No manual project actions are required. User-directed manual testing remains postponed.

## 28. Final Verdict

**PASS.** The confirmed request-contract defect is reproduced, minimally fixed, comprehensively regression-tested, and documented without database, infrastructure, Flutter production, migration, dependency, secret, or user-data changes.
