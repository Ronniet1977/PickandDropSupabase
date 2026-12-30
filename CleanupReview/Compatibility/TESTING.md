The original PostgreSQL-only test record below is supplemented by the [Build 134 Storage integration run](BUILD-134.md).

# Verification record and isolated integration plan

## Reproducible tests completed

The replacement SQL was loaded into newly initialized local PostgreSQL 17.12 clusters. The fixture used Unix sockets only, with TCP disabled. Each test cluster was shut down. No production SQL, production credentials, HTTP Storage requests, cloud deletions or live application actions were used. The activation calls in tests operate only on synthetic data. Fixture DELETE statements target a disposable local table representing object metadata. They are never a production Storage technique.

Run **bash tests/run-tests.sh** from this directory on a Mac with Postgres.app, psql and Python 3.11+. The runner clears connection overrides, starts a new cluster, checks its data directory, creates synthetic auth and object tables, loads the numbered files, uses a local libpq service restricted through SET ROLE and supplies the worker with in-memory synthetic JPEG-like bytes. Raw output is in fixture-results.txt. The three invalid image messages are intentional. The test scripts are for the isolated runner only.

| Exercised | Result expected and observed |
|---|---|
| Baseline-compatible anonymous legacy key insert, repeated upsert and UPDATE, authenticated owner insert | Legacy row still writable, canonical first writes accepted |
| Fresh pickup, delivery and receipt attachment plus pump alias, expense alias, manual delete and changed generation | Only three unambiguous original links enter the work queue |
| Driver archive attempt under observation, unauthorized function/table privileges | Rejected |
| Malformed bytes and stale registration version, then valid worker read and second sweep | No unsafe registration, three successful registrations, zero duplicate work |
| Gate off, operator window, wrong session, mutation and second attachment attempts | No permit while off, wrong session cannot remove, update denied and issued link protected |
| Renamed driver, lost response, repeated finish while disarmed, receipt completion, key reuse | Confirmed absence reconciles once. Tonnes, delivery path, fuel amount and pump references remain. Reinsert denied |
| Concurrent disarm and permit with real connection lock wait | Waiting permit blocked, old reservation invalid even after re-arm |
| Concurrent shared expense reference and permit with real connection lock wait | Link takes precedence and candidate becomes held |

The original proposal was reviewed as source, not installed. These tests use simplified local schemas and synthetic roles, not an actual Supabase Storage process. Most business-table fixture setup runs as the cluster owner, with simulated auth claims. Storage mutation tests explicitly switch roles. The worker's production HTTPS path and the iOS PhotoKit path were not exercised. No iOS change is included.

## Required staging matrix before any approval

Use a fresh disposable Supabase stack, synthetic accounts, separate keys, fake JPEGs with known SHA-256 values, and retained pre/post manifests. Block outbound production routes and notifications. Use source-verified builds configured for staging only. Do not sign a published app into staging by changing real production settings. Never run these tests against live loads.

1. **Baseline and mixed clients.** Replay Build 132 anonymous PUT with x-upsert true for both pump and receipt, including retries, duplicate keys, partial upload, anonymous GET and the old receipt removal flow in a fake bucket. Compare REST fuel insert and edit, bulk close, and saved flags before and after each migration stage. Exercise 133 POST without upsert, historical reads, ticket scanning, authenticated exports, admin and driver access and both photo-free and photo-backed load delivery. Verify no capture during coexistence.
2. **Real registration.** Test the private libpq login and isolated HTTPS reader with only permitted privileges. Verify bad issuer, wrong project, expired reader token, redirects, transformed responses, cache staleness, wrong media, truncated or oversized payload, pagination above 50, concurrent workers, worker crash and rescan. Compare trusted bytes, generation and app hash. Deny missing owner/version, uploader mismatch, duplicate names, inactive user, on-behalf-of entry, wrong role, driver reassignment, old timestamps, URLs, percent-encoded aliases and legacy keys. Confirm no privileged credentials reach the device.
3. **Storage guarantees.** Probe replace, PUT, POST upsert, update, signed upload, stale resumable upload, move, copy, direct S3, administrative tools and bypass writers in the disposable stack. Race writes before observation, during hash, after reserve, during DELETE and after completion. Inspect the Storage service's actual request role, underlying object generation and delete ordering. Test prefix neighbors and batch requests. If old in-flight writes, alternate references, same-key resurrection or catalog/blob divergence are possible, reject activation.
4. **Authorization and races.** Check zero-knowledge direct RPC calls, wrong owner, missing or deleted sessions, admin revocation, expired permit, same-user relogin, concurrent admins, JWT rotation, tenant isolation, grant inheritance and disarm during an active operation. Try late shared links from each of the five fields, multi-row moves and updates, rollback, forced lock timeout, trigger order and failed finalization. Test actual RLS as each client role. Verify only the exact authorized object can disappear.
5. **Interrupted recovery.** Kill the app after every durable transition, simulate 2xx with object still present, timeouts before and after removal, lost finish response, empty local journal, replacement file, corrupt journal, and inaccessible Photos. Verify paths clear only for confirmed absence and the precise archived record. Preserve original timestamps and saved indicators. Verify idempotent retries, an unarchived record appearing between attempts, emergency off and operator hold of intact objects.
6. **Business regression and rollout drill.** Verify linked and unlinked deletes, rename across all four history tables, driver reassignment, reopen, duplicate checks, edit amount, rate, hours and tonnage, notifications, shifts, dates, invoices, fuel reports and historical PDFs. Compare snapshots of all non-photo fields and totals across multiple pages. Include no-photo and shared-photo cases. Exercise rollback before issue and after a lost response. Confirm an issued link is visibly blocked and support can resolve it. Test fleet-sized queries, migration locks, worker duration and permit expiry under realistic latency.

Approval requires preserved workflows, zero unintended deletion, independently confirmed provenance and object immutability, complete recovery evidence and operator sign-off. A passing local suite cannot substitute for these checks.
