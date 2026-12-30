# Build 134 · Close Week validation

**Ready for review. No deployment.** One Close Week action completed the eligible export, archive and authorized removal path in an isolated Supabase Storage API environment. Production deletion remains unavailable without the separately reviewed backend, verified immutable storage, active registrar and explicit operator approval. No production service, policy, minimum build, record or cloud picture was changed. No app release was submitted.

## Implementation

- Cloud build evidence most recently showed 133. The local project uses 134 in both configurations. This does not reserve a cloud build number.
- The registrar can independently hash attributable original photos for a delivered load or fuel entry before weekly archive. Pending pickups are excluded until delivery. Archived backlog remains eligible. Only the private queue and registration check use the relaxed archive condition. The public reservation, permit, Storage DELETE policy and finish transaction still require the unique archived association.
- Keep the registrar running in watch mode. When an eligible archived object is still being registered, the app repeats reservation after rechecking administrator authorization. The batch shares thirty two-second delays. Network latency is additional. No blind retry of a Storage DELETE occurs. Timeout, missing backend, disarmed gate, legacy objects, conflicts and unverifiable content leave work pending. A safe refusal takes precedence over same-action removal.
- The app verifies the original bytes and album membership before archiving, archives by conditional PATCH, checks the SHA-256 digest again before requesting a session-specific permit and journals the attempt. Only the server finish transaction can confirm absence and clear the associated path. The app preserves receipt flags, saved timestamps and historical business fields.
- After an interruption **Retry Photo Cleanup** uses the Close Week service with empty active inputs. It processes eligible archived paths, not just the last batch. It can reconcile a completed operation or resume a remaining authorized removal without closing new work. It does not archive a partially completed batch's unarchived rows. Review those before invoking normal Close Week again. Manual Save actions still do not delete.
- Keep the proposed backend absent while Build 132 devices remain. The isolated legacy request test does not certify every driver device or production policy. Retire legacy administrators first because 132 has an older destructive receipt flow. See [rollout and rollback](ROLLOUT.md). The numbered SQL files are a proposal for a fresh backend installation. They are not an incremental upgrade over any previously installed draft.

## Results

| Check | Outcome |
|---|---|
| Xcode 27.3 unsigned Debug generic iOS Simulator and Release generic iOS device | Both passed. Both compiled Info.plist files report 134. |
| Existing Swift offline fixtures | 27 passed, including session changes, lost responses, denied permission, partial archive, missing proof and duplicate bytes |
| Isolated PostgreSQL policy, registrar and lock-race tests | Passed, including disarm and shared-reference races |
| Supabase Storage API 1.33.0, local file backend, PostgREST 13.0.7, PostgreSQL 17.12 | Passed twice, including the packaged runner |
| Legacy driver-name anonymous PUT with upsert twice and GET | HTTP 200 on all three. Legacy bytes remained after cleanup. |
| Before archive | All three original hashes registered. An attempted replacement failed. An unauthorized early DELETE returned 200 and an empty array, and the original remained readable. |
| Simulated album denial | Zero new archives and zero removals |
| One normal Close Week call | Three associations verified, one load and one fuel row archived, three deletions confirmed, zero pending. Both ticket timestamps and the receipt flag/time were present. Ticket number, tonnage, rate and amount matched the inputs. |
| Late registration and interruption | A new receipt registered during the action. The test process exited immediately after successful Storage removal, before finish. The next process reconciled the prior deletion. A newly delivered load and a new fuel entry remained active. Only the legacy file remained on disk. |

[Captured summary](BUILD-134-results.txt) · [Test sources](tests/storage) · [Remaining staging matrix](TESTING.md)

## Scope and reproducibility

The test used the official [Supabase Storage source tag](https://github.com/supabase/storage/tree/v1.33.0) and [PostgREST release](https://github.com/PostgREST/postgrest/releases/tag/v13.0.7) locally. This is not a version match to a verified production deployment. The test ran the real Storage API, RLS, registrar hashing and database writes, plus the Swift coordinator, conditional archive methods, REST and Storage request code. The harness routes directly to loopback instead of Kong. It substitutes signed synthetic identities and session rows for hosted Auth, a local reader for the registrar HTTPS origin and a disk-backed JPEG album for PhotoKit. It uses synthetic data only. It does not run the iPhone UI, verify the hosted reader credentials or exercise production S3, signed upload, service-role bypass or replication behavior. Physical iPhone validation remains necessary before release.

To reproduce on an isolated Apple Silicon Mac with Postgres.app 17, Xcode, Python 3, Node 25 and npm, unpack those runtime releases outside the project. In the clean Storage source directory install the pinned lockfile dependencies with scripts disabled and rebuild fs-xattr using the local Node headers. For this run the commands were npm ci --ignore-scripts --engine-strict=false --no-audit --no-fund and npm rebuild --offline --nodedir=/opt/homebrew fs-xattr. From CleanupReview/Compatibility run the following.

    bash tests/run-tests.sh
    bash ../run-offline.sh
    bash tests/storage/run-local.sh /absolute/path/to/storage-1.33.0 /absolute/path/to/postgrest

The Storage runner uses private temporary work files, no TCP listener for PostgreSQL, and loopback ports 58648–58650. It loads only synthetic schema fixtures, stops the services on exit and leaves a temporary directory for diagnosis. Run only on an isolated test host. The fixture identity, broad baseline grants and temporary credentials are not deployment settings. Do not run any individual test SQL against an existing project.
