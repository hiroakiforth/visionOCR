import Foundation
import Vision
import VisionKit
import NaturalLanguage
import AppKit
import PDFKit
import CoreImage
import CoreImage.CIFilterBuiltins

// MARK: - OCR models

struct OCRChar: Codable {
    let ch: String
    let confidence: Float
    let bbox: RectN // normalized (0..1)
}

struct OCRWord: Codable {
    let text: String
    let confidence: Float
    let bbox: RectN
    let chars: [OCRChar]?
}

struct OCRLine: Codable {
    let text: String
    let confidence: Float
    let bbox: RectN
    let words: [OCRWord]?
    // "livetext" = VisionKit ImageAnalyzerによる補完行 (bboxなし・縦書き対応)。
    // nil = Vision (VNRecognizeTextRequest) による通常の行。
    let source: String?

    init(text: String, confidence: Float, bbox: RectN, words: [OCRWord]?, source: String? = nil) {
        self.text = text
        self.confidence = confidence
        self.bbox = bbox
        self.words = words
        self.source = source
    }
}

struct OCRRowBlock: Codable {
    let index: Int
    let bbox: RectN
    let text: String
    let lineIndexes: [Int]
}


struct OCRParagraph: Codable {
    let index: Int
    let bbox: RectN
    let text: String
    let lines: [OCRLine]
}

struct OCRBlock: Codable {
    let index: Int
    let bbox: RectN
    let text: String
    let paragraphs: [OCRParagraph]
}

struct OCRBlockCandidate: Codable {
    let name: String
    let algo: String            // "adaptive" / "legacy"
    // legacy用パラメータ (adaptive時は参考値)
    let overlapMin: Double
    let gapMax: Double
    let paraGapThreshold: Double
    // adaptive用パラメータ (行高相対、legacyではnil)
    let vGapFactor: Double?
    let alignTolFactor: Double?
    let blocks: [OCRBlock]
}


struct KeywordHit: Codable {
    let keyword: String
    let matchText: String
    let bbox: RectN
    let pageIndex: Int
}

struct KeyValuePair: Codable {
    let key: String
    let value: String
    let keyBox: RectN
    let valueBox: RectN
    let pageIndex: Int
    let method: String      // "right" / "below"
    let score: Double
}

struct OCRPageResult: Codable {
    let pageIndex: Int
    let fullText: String

    // always present
    let lines: [OCRLine]

    // when granularity == full
    let blocks: [OCRBlock]?
    let blockCandidates: [OCRBlockCandidate]?
    let rowBlocks: [OCRRowBlock]?
    let keywordHits: [KeywordHit]?
    let keyValues: [KeyValuePair]?

    // when deskew enabled and segmentation found
    let documentQuad: DocumentQuad?
    let documentConfidence: Float?
}

struct FormParseResult: Codable {
    var name: String?
    var phone: String?
    var email: String?
    var date: String?
    var amount: String?
    var address: String?
    var rawHints: [String: String] = [:]
}

