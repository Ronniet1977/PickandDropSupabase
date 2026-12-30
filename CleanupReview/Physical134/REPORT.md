# Build 134 · Physical iPhone Photos acceptance

See the [patched source retest](../PhotoKit134Fix/REPORT.md). The delivery and receipt sizes below were corrected from the original resource measurements.

**Decision — failed. Keep automatic cloud deletion disabled.** The app wrote all three photographs into the intended albums and then reported three failures. An immediate unguarded retry risks additional copies. Do not treat visible pictures as verified exports.

Tested on a physical iPhone 17 Pro running iOS 26.7.3. Device logs are in UTC, 2026-12-30 01:45–01:47. The local Build 134 revision was f81c296a234c86e4f6cdaeb027e670097d9d5985.

## Results

| Acceptance condition | Observation | Verdict |
|---|---|---|
| Denied Photos access | PhotoKit status 2. Both tickets and the receipt failed with the expected permission error. No successes. | Pass |
| Actual Apple Photos creation | PhotoKit status 3. Three distinct synthetic images were found using the identifiers recorded by the save operation. | Pass |
| Pick & Drop Tickets | Album count increased from 2 to 4. Both original ticket identifiers were present once each. | Pass |
| Pick & Drop Fuel Receipts | Album count increased from 4 to 5. The receipt identifier was present once. | Pass |
| Original file SHA-256 | Zero of three full-file hashes matched. Two independent PhotoKit readers agreed with each other for each asset. The app returned “Unable to save the picture to the album” for each. | Fail |
| Duplicate prevention | Zero of three existing assets were reused. The repeat reached the new-write branch three times. A test-only guard prevented all additional writes. Counts stayed at 4 and 5. | Fail |
| Staging integrity | At shutdown both rows were still unarchived. The backend still held three objects with their initial hashes. | Pass |

## File evidence

| Image | Backend bytes | PhotoKit original bytes | Difference | JPEG scan through EOF |
|---|---:|---:|---:|---|
| Pickup P-134 | 66,693 | 72,627 | +5,934 | Identical SHA-256 |
| Delivery D-134 | 67,140 | 73,132 | +5,992 | Identical SHA-256 |
| Receipt F-134 | 64,751 | 70,519 | +5,768 | Identical SHA-256 |

The SHA-256 differences occur before the JPEG start-of-scan marker in these fixtures. The scan comparison is diagnostic only. It does not certify complete file identity, orientation, color profile or arbitrary image formats. The test did not determine exactly which pre-scan fields changed or prove that every camera JPEG would change. The supplied synthetic JPEGs were generated with AppKit.

Build 134's PhotoAlbumManager.matches compares the complete original returned by PHImageManager against the source digest. Its save method records the asset ID before verification. When the digests differ, the first save throws. A later cache lookup finds the same asset but treats that mismatch as a reason to create a new asset. The direct original-resource read via PHAssetResourceManager independently returned the same larger file as PHImageManager. The identifiers and album membership were valid.

**Recommended next change** — distinguish an existing but unverified asset from a missing one. Recheck or flag an unresolved mismatch without writing another copy. Preserve the source hash and the verified Photos evidence separately. Keep the existing deletion barrier until an approved integrity rule passes a fresh physical test, including negative cases for changed content and orientation. No verification rule was loosened in this review.

## Test boundaries

The initial tests compiled the original Build 134 PhotoAlbumManager, TicketPhotoArchiveManager, FuelReceiptManager, PhotoExportResult and WeeklyPhotoCleanup source files unchanged, with the original load and fuel models. Two temporary development app identifiers kept permission decisions separate from the installed app. They used the real iOS Photos framework and library. This was a source-level Photos acceptance test, not a production app launch or an end-to-end live backend test.

A private PostgreSQL cluster, PostgREST and Supabase Storage API on the Mac served exactly one synthetic delivered load and one fuel record. The Mac fetched the staging rows and original JPEGs, independently hashed them, and included the snapshot in the signed test apps. A fixture session and read-only download adapters replaced live authentication and phone networking. The phone verified the snapshot against the backend manifest before using Photos. No live credentials, cloud deletion, database mutation by the phone, archive, or minimum-version gate was involved.

The read-only diagnostic accessed the three test identifiers and album counts. The guarded repeat replaced only the code following the duplicate decision in a temporary copy. It proves the branch taken without creating additional copies. Both test apps were uninstalled, the staging services stopped and the existing Build 134 installation remained in place. The three synthetic pictures remain in the two Apple Photos albums and may sync if the device uses iCloud Photos.

## Evidence and retest

- [Backend manifest and SHA-256 values](evidence/fixture.json)
- [Denied access](evidence/deny.txt) · [Initial save errors](evidence/first-save.txt) · [Independent inspection](evidence/inspection.txt) · [Guarded repeat](evidence/repeat.txt) · [Backend shutdown](evidence/backend.txt)
- [Exact pickup](evidence/pickup.jpg) · [Exact delivery](evidence/delivery.jpg) · [Exact receipt](evidence/receipt.jpg)
- [Isolated test harness instructions](harness/README.md)
