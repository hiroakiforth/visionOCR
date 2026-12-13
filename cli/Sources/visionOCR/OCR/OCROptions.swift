import Foundation
import Vision
import VisionKit
import NaturalLanguage
import AppKit
import PDFKit
import CoreImage
import CoreImage.CIFilterBuiltins

// OCR options (moved unchanged from main.swift; filled in by OCRCommand)

enum OutputFormat: String { case json, scsv }
enum Granularity: String { case simple, full }
enum KVMode: String { case right, rightThenBelow = "right-then-below", below }

struct CLIOptions {
    var inputPath: String
    var outPath: String?
    var lang: String = "ja-JP,en-US"
    var format: OutputFormat = .json
    var minConfidence: Float = 0.2

    // Multi-candidate selection (Live Text-like)
    var useAltCandidates: Bool = true
    var altCandidatesCount: Int = 3
    var altConfidenceThreshold: Float = 0.50

    var parseForm: Bool = false
    var pdfDPI: CGFloat = 220
    var granularity: Granularity = .simple
    var keywords: [String] = []

    // deskew + KV
    // deskew: PDF入力ではデフォルトoff(レンダリング画像は既に平坦なため)
    var deskew: Bool = true
    var kvLabels: [String] = []
    var kvMode: KVMode = .rightThenBelow
    var kvMaxXGap: Double = 0.35
    var kvMinYOverlap: Double = 0.35
    var kvMaxYGap: Double = 0.25

    // OCR preprocessing (PDF入力ではデフォルトoff)
    var preprocess: Bool = true
    // "manual"  = grayscale + contrast + gamma + sharpen + unsharp
    // "enhance" = CIDocumentEnhancer (書類向けに調整済みのApple製フィルタ)
    var preMode: String = "manual"
    var preContrast: Double = 1.35
    var preSharpness: Double = 0.7
    var preGamma: Double = 0.95
    var preUnsharpRadius: Double = 1.4
    var preUnsharpIntensity: Double = 0.55

    // Two-pass OCR
    // preprocess有効時: 前処理あり画像 × 前処理なし画像 の2パス(前処理の副作用ヘッジ)
    // preprocess無効時: minTextHeightを変えた2パス(従来動作)
    var twoPass: Bool = true
    var pass1MinTextHeight: Double = 0.012
    var pass2MinTextHeight: Double = 0.006
    var mergeIoU: Double = 0.60

    // Vision OCR revision
    // "auto" = do not set request.revision
    // "3"    = force VNRecognizeTextRequestRevision3 (macOS 13+)
    var ocrRevision: String = "3"

    // 言語補正 (伝票番号・型番など補正が誤動作する文書ではoff推奨)
    var langCorrection: Bool = true

    // Block candidates preset selection. Comma-separated: tight,normal,loose,columns
    // If omitted/empty => output all presets.
    var blockPresets: String = ""

    // Row (horizontal) grouping parameters (rowBlocks output)
    var rowYDeltaFactor: Double = 0.25
    var rowXGapFactor: Double = 1.50

    // rowBlocks output mode: lines (one per OCR line) or grouped (horizontal grouping)
    var rowMode: String = "lines"

    // "columns" preset parameters (avoid merging across columns)
    var columnsOverlapMin: Double = 0.32
    var columnsGapMax: Double = 0.045
    var columnsParaGap: Double = 0.070

    // Block grouping algorithm
    // "adaptive" = 行高相対しきい値 + 左端/右端そろえ判定 + Union-Find (推奨)
    // "legacy"   = 従来の貪欲クラスタリング (固定正規化しきい値)
    var blockAlgo: String = "adaptive"
    var blockVGapFactor: Double = 1.0    // 縦ギャップ許容 (行高の倍数)
    var alignTolFactor: Double = 0.7     // 左端/右端そろえ判定の許容 (行高の倍数)
    var paraGapFactor: Double = 1.8      // 段落分割 (ブロック内行間中央値の倍数)

    // KV: 値の折返し行連結 (住所など複数行の値)
    var kvMultiline: Bool = true

    // OCRエンジン
    // "vision"   = VNRecognizeTextRequest のみ (bbox付き、縦書き非対応)
    // "livetext" = VisionKit ImageAnalyzer のみ (縦書き対応、bboxなし・テキストのみ)
    // "both"     = Vision の結果に、Visionが検出できなかった行 (縦書き等) を
    //              ライブテキストからテキストのみ補完 (source: "livetext")
    var engine: String = "vision"
}
