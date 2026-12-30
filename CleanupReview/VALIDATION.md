# Build 133 · Close Week photo cleanup

**Review status — client builds passed. Production deletion remains blocked.** No production service was queried. No SQL or policy changes were executed. There was no application launch, real photo export, archive or deletion. Deon's three loads were untouched. No staging, commit, push or Xcode Cloud action took place.

## Scope of the local changes

- Reports/ReportsView.swift keeps the two manual exports separate. The destructive Close Week confirmation mentions permanent deletion, archived backlog and pump exclusions.
- CloseWeekService.swift checks the original user and login generation and calls the existing active-admin RPC. It loads delivered unarchived loads, active fuel and archived rows that still contain picture paths. It uses the existing conditional archive methods. Its private initializer confines the Storage DELETE implementation to Close Week.
- WeeklyPhotoCleanup.swift implements the batch barrier, protected journal, guarded cleanup and recovery. PhotoAlbumManager.swift rechecks the exact original bytes and album membership. Both storage managers request uncached downloads. Manual exports never call reserve, permit, finish or remove.
- The Xcode target includes both new Swift files. Both version settings remain 133. The prior local project changes, login fixes, pagination, invoice generators, billing, rates, scanning, notification and driver code remain in place. No version-gate change was made during this update.
- This review directory is outside the app target. Fixtures use synthetic UUIDs and bytes, with no production configuration, credentials or network transport.

## Ordering and recovery

1. A single Close Week runs per process. Checks cover session generation, user ID, token presence, cancellation and repeated active administrator authorization. A changed login stops further work. An already dispatched write cannot be recalled. The proposed server enforcement is required at the actual write boundary.
2. Photos are downloaded into the existing Pick & Drop Tickets and Pick & Drop Fuel Receipts workflows. SHA-256 covers original file bytes. Reuse requires an exact album asset match. An atomically replaced, protected Application Support file keyed by project records record ID, type, path, digest, local asset identifier, verification time and whether removal was attempted. Journal write or decoding failure stops processing. UserDefaults is only a lookup optimization.
3. All applicable present images must pass export and revalidation before any weekly archive or deletion. A missing object is never treated as proof by itself. A previously archived missing image may be reconciled only against the server's earlier permitted export and confirmed absence. An unsafe read path or unverifiable missing file stops the batch. A readable legacy key can be exported but cannot be removed.
4. Conditional archives run one record at a time. If one fails, earlier archives remain and cleanup does not start. Refresh and review before retrying. A later Close Week includes newly eligible records along with any earlier archived paths. There is no cross-record transaction.
5. The client rejects noncanonical keys and visible shared references, including pump aliases. The server must independently check all rows irrespective of client visibility. Reservation binds record, kind, owner, bucket, object ID, immutable generation and trusted digest. After reservation the client downloads again, compares hashes, rechecks Photos, requests a short-lived permit and persists intent before a single exact-key Storage call. DELETE is never automatically replayed on an authentication error.
6. Only the server finish transaction can clear a path. A Storage HTTP success alone does not count. The proposal checks the generation-specific permit, absence in Storage's authoritative object catalog, unique archived association and prior digest. It updates just the appropriate path and saved metadata, preserving existing saved times, setting the fuel receipt flag, and committing the ledger completion together. No storage metadata is directly deleted with SQL.
7. A lost removal response leaves the path and journal pending. If the file still exists, retry requires a fresh export check and permit. If absent, the earlier ledger permits reconciliation without a second removal. A lost finish response can be reconciled by the journal even when the path is already cleared. Archived paths and the server ledger support recovery after device journal loss. A previously completed transaction with no remaining path needs no further cleanup.
8. The summary distinguishes verified photo associations, confirmed archive counts by record type, confirmed new removals, recovered earlier removals, retained pictures and pending work. Retained counts reflect successfully read associations for which no removal was attempted in this run. Pending includes retained items, failed or unread paths and unknown outcomes. Counts overlap and are not additive. Shared references can count twice. A preflight failure reports that inventory could not be loaded.

## Deployment blockers and proposed backend

**Do not install cleanup-proposal.sql as-is.** It is a review draft. Neither the schema nor its policy semantics have been checked against a live project. No enable statement or automatic backfill is provided. If the RPC is missing, archive can still finish, while the app retains the objects and reports the missing safety check.

- The client cannot establish that a path is write-once. A second hash cannot prevent a write after the read. The proposed restrictive policies prohibit overwrites and prevent reuse of bound keys. Verify all real upload, replace, copy, move, signed URL, multipart, administrative and service-role paths plus in-flight writes in isolated staging. Require enforceable write-once behavior from trusted registration through deletion and permanent key non-reuse. If any writer can bypass these guarantees, keep the gate off.
- A trusted server-side registrar must independently attest the uploader's association with the archived record, read the original from the immutable generation and supply its digest and identity to the private register_verified hook. This trusted source is not present in the local app. The draft does not grant registration to clients. A driver name, filename or current admin alone is insufficient. Leave unprovable historical photos unbound. Bound records intentionally reject reassignment and path removal until completion. Review the impact on manual edits and row deletion before rollout.
- Validate the exact table and column names, data types, status values, owner_id and version semantics, saved timestamp fields, auth.sessions access, RPC search paths, effective grants, RLS and administrator function behavior. Verify that every tenant and reference source is covered, including alternate encodings and legacy URL aliases. The draft covers literal paths in both ticket fields, both fuel fields and expense receipts. It presumes the existing single-company admin model. Multi-company deployments require explicit tenant scoping before activation.
- Confirm that Storage enforces the restrictive DELETE policy at mutation time using the caller JWT, and that object-catalog absence means the original is gone for the relevant storage implementation. This is logical object deletion, not proof of physical erasure from backups or caches. Require a stronger trusted backend if the catalog or policies do not provide these semantics. The service must not allow bypass roles, conflicting permissive routes or unaudited direct metadata writes.
- The ledger records an authenticated administrator's app attestation of Apple Photos verification. The server cannot independently inspect a device's Photos library. Validate the trust model before deployment. Session logout on the device prevents new local requests but does not revoke a previously issued JWT at the server. Review session revocation and the 30-second permit window.
- Run a separate disposable-backend review with simultaneous admin clients, row edits, new shared links, role revocation, key replacement, SQL rollback, retry after app termination and permission changes. Check for lock contention, trigger conflicts and query cost on large backlogs. A broad archived backlog can extend Close Week and require iCloud downloads.
- Background references include Supabase's [Storage deletion guide](https://supabase.com/docs/guides/storage/management/delete-objects) and [Storage access control guide](https://supabase.com/docs/guides/storage/security/access-control). Neither establishes what policies are installed on this project.

## Validation results

| Check | Result |
|---|---|
| Xcode 27.3 (27C47), Debug, generic iOS Simulator, unsigned | Passed |
| Xcode 27.3 (27C47), Release, generic iOS device, unsigned | Passed |
| Project plist lint and git whitespace checks | Passed |
| Isolated Swift workflow fixtures | 27 of 27 passed |
| Physical iPhone, PhotoKit, Supabase integration, SQL and policy execution | Not run |

The first Debug attempt exposed missing target membership, corrected before both final builds. Existing compiler warnings include multiline return expressions in DriverFilesView and FuelReportsView and an unused formatter in WeeklyInvoiceGenerator. The offline checks compile the actual cleanup coordinator and journal with the local load and fuel models. They simulate storage, Photos, authorization, archive and RPC responses. No mock is compiled into the app. Duplicate content uses synthetic bytes and a simulated album. No claim is made about device permissions, live policy enforcement or real-world deletion from these tests.

Run the suite from the project root with the following command.

    bash CleanupReview/run-offline.sh

| Scenarios | Expected outcome confirmed |
|---|---|
| driver, denied, missing, missingAsset, switch, traversal, corrupt | No archive or deletion after a failed precondition |
| partial | First archive survives, no early deletion, archived and active records recovered on retry |
| logout, revoked, refused | No removal after session change, admin revocation or permit refusal |
| changed, ownership, sharedOutside, mutable, unavailable | Changed bytes or unavailable server guarantees block removal |
| duplicate | Three verified associations across two album assets, each distinct eligible key removed once |
| shared, wrongType, pumpAlias | Unsafe keys retained, legacy pump object excluded |
| beforeDelete, lostDelete, dbFailure, lostFinish, falseSuccess | Recovery after interrupted removal, missing responses, failed database update or misleading HTTP success |
| noProof, coldRecovery | Unproven absence stops the batch, earlier server proof recovers without local history |

The captured fixture output is in results.txt. Physical acceptance should separately cover both manual actions, album names, denied and limited Photos access, archived invoice totals, ticket scanning, notifications and ordinary driver actions with nonproduction accounts and data only.
