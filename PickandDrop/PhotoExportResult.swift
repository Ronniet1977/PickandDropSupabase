//
//  PhotoExportResult.swift
//  PickandDrop
//
//  Created by Ronald Thayer Jr on 12/29/26.
//

import Foundation

struct PhotoExportResult {

    var total = 0
    var verified = 0
    var failed = 0

    var failures: [String] = []

    var isSuccessful: Bool {
        failed == 0 && verified == total
    }

    mutating func recordSuccess() {
        total += 1
        verified += 1
    }

    mutating func recordFailure(_ message: String) {
        total += 1
        failed += 1
        failures.append(message)
    }
}
