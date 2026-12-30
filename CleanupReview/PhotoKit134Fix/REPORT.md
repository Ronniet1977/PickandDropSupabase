# Build 134 PhotoKit verification retest

Local changes against f81c296. Physical iPhone 17 Pro, iOS 26.7.3, 2026-12-30 UTC. This supersedes the [initial failure](../Physical134/REPORT.md) for the patched source only.

## What changed on disk

For each of six synthetic pairs the only difference was JPEG APP1 EXIF, starting at offset 20. The prefix through the marker and the entire suffix after the segment matched byte for byte, including coding tables, frame, compressed image and EOI. JFIF density stayed unchanged. APP1 lengths below include the length field.

| Input | Source bytes | Photos bytes | Increase | APP1 length | Embedded JPEG bytes |
|---|---:|---:|---:|---:|---:|
| AppKit pickup | 66693 | 72627 | 5934 | 64 → 5998 | 5714 |
| AppKit delivery | 67140 | 73132 | 5992 | 64 → 6056 | 5772 |
| AppKit receipt | 64751 | 70519 | 5768 | 64 → 5832 | 5548 |
| UIKit pickup | 74236 | 80142 | 5906 | 140 → 6046 | 5750 |
| UIKit delivery | 76320 | 82401 | 6081 | 140 → 6221 | 5925 |
| UIKit receipt | 50533 | 56280 | 5747 | 140 → 5887 | 5591 |

* AppKit 960×640 gained XResolution and YResolution (011A/B, shared 0/0 placeholder at TIFF offset 74), ResolutionUnit (0128, inches) and ColorSpace (A001, sRGB). The EXIF pointer (8769) moved from 26 to 90.
* UIKit 1200×840 retained orientation 1 (0112), inch units and sRGB. Both resolution values changed from 216/1 at offsets 74 and 82 to the shared 0/0 placeholder at 86. EXIF moved from 90 to 102.
* Both gained centered YCbCrPositioning (0213 = 1), ExifVersion (9000 = 0221), ComponentsConfiguration (9101 = 01 02 03 00), FlashpixVersion (A000 = 0100) and SceneCaptureType (A406 = 0). Pixel dimensions A002/A003 stayed unchanged.
* IFD0 now links to IFD1 at 180 or 192 instead of zero. IFD1 adds JPEG compression (0103 = 6), 72/1 resolution on both axes with inch units, thumbnail offset (0201 = 274 or 286), length (0202), a 160×107 or 160×112 thumbnail and two zero padding bytes. All offsets are TIFF-relative.

## Acceptance and limits

Storage and journal proofs retain the full original SHA-256. A JPEG must pass structural checks and ImageIO decoding. For a differing Photos hash, only the two measured layout families qualify. Rebuilding the source EXIF must reproduce the complete source hash, and decoded sRGB pixel hashes must match. Orientation, dimensions, density and all non-EXIF bytes are bound by reconstruction. The new thumbnail has no source counterpart. Its structure, dimensions, aspect and decoding are checked on first read, then the whole Photos file hash is pinned locally. Cache loss removes this supplementary pin. Unknown rewrites, files over 32 MiB or frames over 50 MP fail closed. These tests do not establish behavior on other OS versions or every camera format.

The signed isolated test apps used the patched project managers, real Photos and synthetic inputs with isolated session and read adapters. The AppKit inputs were byte-compared with the original staging fixtures. UIKit inputs used ticket quality 0.75 and receipt quality 0.45. No live backend archive or delete was exercised.

* [Full access](save.txt) verified all six prior assets twice with stable IDs and album counts. A lost index recovered the same pickup. Missing IDs, wrong album, different JPEG, truncated source and changed data at a known path failed. An invalid existing journal proof now stops progress instead of allowing replacement.
* Three fresh images marked 134 FIXED passed write, repeat under a different path and proof recheck. Pick & Drop Tickets grew from 6 to 8, Pick & Drop Fuel Receipts from 6 to 7. Both temporary apps were removed. The installed original remains unchanged. Nine synthetic assets remain across the initial test, UIKit calibration and fixed run.
* [Denied](deny2.txt) rejected all three with the required permission error. Zero saves.
* Unsigned Xcode Debug simulator and Release generic iOS builds succeeded. All 27 [offline cleanup scenarios](fixtures.log) passed. Run `bash CleanupReview/PhotoKit134Fix/run.sh` from the project root on macOS with Xcode to verify the twelve file checksums and [optimized regression checks](regression.log). These include wrong proof, orientation, malformed EXIF, preview damage, coding table, frame, scan, truncation and trailing data mutations.

No deployment, production access, policy or version changes. Deletion activation remains outside this test.
