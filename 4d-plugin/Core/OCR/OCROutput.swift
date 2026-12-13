import Foundation
import Vision
import VisionKit
import NaturalLanguage
import AppKit
import PDFKit
import CoreImage
import CoreImage.CIFilterBuiltins

func writeOutput(options: CLIOptions, pages: [OCRPageResult], form: FormParseResult?) throws {
    let outPath = options.outPath ?? "-"

    if options.format == .json {
        struct Bundle: Codable {
            let input: String
            let lang: String
            let granularity: String
            let deskew: Bool
            let keywords: [String]
            let kvLabels: [String]
            let kvMode: String
            let kvMaxXGap: Double
            let kvMinYOverlap: Double
            let kvMaxYGap: Double
            let preprocess: Bool
            let preMode: String
            let preContrast: Double
            let preSharpness: Double
            let preGamma: Double
            let preUnsharpRadius: Double
            let preUnsharpIntensity: Double
            let twoPass: Bool
            let pass1MinTextHeight: Double
            let pass2MinTextHeight: Double
            let mergeIoU: Double
            let ocrRevision: String
            let langCorrection: Bool
            let ocrLanguages: [String]
            let useAltCandidates: Bool
            let altCandidatesCount: Int
            let altConfidenceThreshold: Float
            let blockPresets: [String]
            let rowMode: String
            let rowYDeltaFactor: Double
            let rowXGapFactor: Double
            let blockAlgo: String
            let blockVGapFactor: Double
            let alignTolFactor: Double
            let paraGapFactor: Double
            let kvMultiline: Bool
            let engine: String
            let pages: [OCRPageResult]
            let form: FormParseResult?
        }
        let bundle = Bundle(
            input: options.inputPath,
            lang: options.lang,
            granularity: options.granularity.rawValue,
            deskew: options.deskew,
            keywords: options.keywords,
            kvLabels: options.kvLabels,
            kvMode: options.kvMode.rawValue,
            kvMaxXGap: options.kvMaxXGap,
            kvMinYOverlap: options.kvMinYOverlap,
            kvMaxYGap: options.kvMaxYGap,
            preprocess: options.preprocess,
            preMode: options.preMode,
            preContrast: options.preContrast,
            preSharpness: options.preSharpness,
            preGamma: options.preGamma,
            preUnsharpRadius: options.preUnsharpRadius,
            preUnsharpIntensity: options.preUnsharpIntensity,
            twoPass: options.twoPass,
            pass1MinTextHeight: options.pass1MinTextHeight,
            pass2MinTextHeight: options.pass2MinTextHeight,
            mergeIoU: options.mergeIoU,
            ocrRevision: options.ocrRevision,
            langCorrection: options.langCorrection,
            ocrLanguages: parseLangList(options.lang),
            useAltCandidates: options.useAltCandidates,
            altCandidatesCount: options.altCandidatesCount,
            altConfidenceThreshold: options.altConfidenceThreshold,
            blockPresets: parsePresetList(options.blockPresets),
            rowMode: options.rowMode,
            rowYDeltaFactor: options.rowYDeltaFactor,
            rowXGapFactor: options.rowXGapFactor,
            blockAlgo: options.blockAlgo,
            blockVGapFactor: options.blockVGapFactor,
            alignTolFactor: options.alignTolFactor,
            paraGapFactor: options.paraGapFactor,
            kvMultiline: options.kvMultiline,
            engine: options.engine,
            pages: pages,
            form: form
        )
        let data = try JSONEncoder.pretty.encode(bundle)
        try writeData(data, to: outPath)
        return
    }

    // scsv: pageIndex;confidence;text (line only)
    var lines: [String] = []
    lines.append("pageIndex;confidence;text")
    for p in pages {
        for l in p.lines {
            let t = l.text.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: ";", with: "；")
            lines.append("\(p.pageIndex);\(String(format: "%.3f", l.confidence));\(t)")
        }
    }
    let data = (lines.joined(separator: "\n")).data(using: .utf8) ?? Data()
    try writeData(data, to: outPath)
}

// MARK: - String utils

extension String {
    func firstMatch(of pattern: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: []) else { return nil }
        let range = NSRange(self.startIndex..<self.endIndex, in: self)
        guard let m = re.firstMatch(in: self, options: [], range: range) else { return nil }
        for i in 1..<m.numberOfRanges {
            let r = m.range(at: i)
            if r.location != NSNotFound, let rr = Range(r, in: self) {
                let s = String(self[rr])
                if !s.isEmpty { return s }
            }
        }
        if let rr = Range(m.range(at: 0), in: self) { return String(self[rr]) }
        return nil
    }

    func lineValue(afterAnyOf labels: [String]) -> String? {
        let lines = self.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        for (idx, line) in lines.enumerated() {
            for label in labels where line.contains(label) {
                if let v = line.after(label: label) { return v }
                var j = idx + 1
                while j < lines.count {
                    let cand = lines[j].trimmingCharacters(in: .whitespacesAndNewlines)
                    if !cand.isEmpty { return cand }
                    j += 1
                }
            }
        }
        return nil
    }

    func after(label: String) -> String? {
        guard let range = self.range(of: label) else { return nil }
        let tail = self[range.upperBound...]
        let cleaned = tail.replacingOccurrences(of: "：", with: ":").trimmingCharacters(in: .whitespacesAndNewlines)
        var s = String(cleaned)
        for sep in [":", "：", " ", "\t"] {
            if s.hasPrefix(sep) { s = String(s.dropFirst(sep.count)).trimmingCharacters(in: .whitespacesAndNewlines) }
        }
        return s.isEmpty ? nil : s
    }
}
