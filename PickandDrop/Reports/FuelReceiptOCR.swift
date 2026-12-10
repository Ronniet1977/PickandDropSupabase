import Foundation
import UIKit
import Vision

struct FuelReceiptScanResult {
    
    var gallons: Double?
    var pricePerGallon: Double?
    var totalPaid: Double?
    
    var isVerified: Bool {
        
        guard
            let gallons,
            let pricePerGallon,
            let totalPaid
        else {
            return false
        }
        
        return abs(
            gallons * pricePerGallon - totalPaid
        ) <= 0.05
    }
}

enum FuelReceiptOCR {
    
    static func scan(
        image: UIImage
    ) async throws -> FuelReceiptScanResult {
        
        guard let cgImage = image.cgImage else {
            return FuelReceiptScanResult()
        }
        
        let request = VNRecognizeTextRequest()
        
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.recognitionLanguages = ["en-US"]
        
        let handler = VNImageRequestHandler(
            cgImage: cgImage,
            options: [:]
        )
        
        try handler.perform([request])
        
        let lines = request.results?
            .compactMap {
                $0.topCandidates(1).first?.string
            } ?? []
        
        let text = lines.joined(separator: "\n")
        
        return parse(text)
    }
    
    static func parse(
        _ text: String
    ) -> FuelReceiptScanResult {
        
        var result = FuelReceiptScanResult()
        
        let normalized = text
            .uppercased()
            .replacingOccurrences(
                of: ",",
                with: ""
            )
        
        result.gallons = firstNumber(
            pattern: #"(\d+\.\d{1,4})\s*(?:GALLONS?|GAL)\b"#,
            in: normalized
        ) ?? firstNumber(
            pattern: #"\bGALLONS?\s*:?\s*(\d+\.\d{1,4})"#,
            in: normalized
        )
        
        result.pricePerGallon = firstNumber(
            pattern: #"\$?\s*(\d+\.\d{3})\s*/\s*(?:GAL|G)\b"#,
            in: normalized
        ) ?? firstNumber(
            pattern: #"\bDIES(?:EL|L)\b[^\n]*?\$\s*(\d+\.\d{3})\b"#,
            in: normalized
        )
        
        result.totalPaid = firstNumber(
            pattern: #"\bTOTAL\s*:?\s*\$\s*(\d+\.\d{2})\b"#,
            in: normalized
        )
        
        if result.pricePerGallon == nil ||
            result.pricePerGallon == 0 {
            
            if let gallons = result.gallons,
               let total = result.totalPaid,
               gallons > 0,
               total > 0 {
                
                result.pricePerGallon =
                total / gallons
            }
        }
        
        return result
    }
    
    private static func firstNumber(
        pattern: String,
        in text: String
    ) -> Double? {
        
        guard let regex = try? NSRegularExpression(
            pattern: pattern
        ) else {
            return nil
        }
        
        let range = NSRange(
            text.startIndex...,
            in: text
        )
        
        guard
            let match = regex.firstMatch(
                in: text,
                range: range
            ),
            let valueRange = Range(
                match.range(at: 1),
                in: text
            )
        else {
            return nil
        }
        
        return Double(text[valueRange])
    }
}

