import Foundation
import ArgumentParser
import CoreGraphics

extension OutputFormat: ExpressibleByArgument {}
extension Granularity: ExpressibleByArgument {}
extension KVMode: ExpressibleByArgument {}

/// `visionOCR ocr` : 従来の visionOCR の全機能。オプション名・既定値は旧 parseArgs と同じ。
struct OCRCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "ocr",
        abstract: "文字認識 (手書き含む)。レイアウト・キーワード・KV抽出・フォーム解析付き。"
    )

    @OptionGroup var io: InputOptions

    @Option var lang: String = "ja-JP,en-US"
    @Option var format: OutputFormat = .json
    @Option(name: .customLong("min-confidence")) var minConfidence: Float = 0.2

    @Option(name: .customLong("alt-candidates")) var altCandidates: OnOff = .on
    @Option(name: .customLong("alt-count")) var altCount: Int = 3
    @Option(name: .customLong("alt-threshold")) var altThreshold: Float = 0.50

    @Flag(name: .customLong("parse-form")) var parseForm = false
    @Option var granularity: Granularity = .simple
    @Option(help: "カンマ区切り") var keywords: String = ""

    @Option(help: "既定: 画像 on / PDF off") var deskew: OnOff?
    @Option(name: .customLong("kv-labels"), help: "カンマ区切り") var kvLabels: String = ""
    @Option(name: .customLong("kv-mode")) var kvMode: KVMode = .rightThenBelow
    @Option(name: .customLong("kv-max-xgap")) var kvMaxXGap: Double = 0.35
    @Option(name: .customLong("kv-yoverlap")) var kvMinYOverlap: Double = 0.35
    @Option(name: .customLong("kv-max-ygap")) var kvMaxYGap: Double = 0.25

    @Option(help: "既定: 画像 on / PDF off") var preprocess: OnOff?
    @Option(name: .customLong("pre-mode"), help: "manual|enhance") var preMode: String = "manual"
    @Option(name: .customLong("pre-contrast")) var preContrast: Double = 1.35
    @Option(name: .customLong("pre-sharpness")) var preSharpness: Double = 0.7
    @Option(name: .customLong("pre-gamma")) var preGamma: Double = 0.95
    @Option(name: .customLong("pre-unsharp-radius")) var preUnsharpRadius: Double = 1.4
    @Option(name: .customLong("pre-unsharp-intensity")) var preUnsharpIntensity: Double = 0.55

    @Option(name: .customLong("two-pass")) var twoPass: OnOff = .on
    @Option(name: .customLong("pass1-min-text-height")) var pass1MinTextHeight: Double = 0.012
    @Option(name: .customLong("pass2-min-text-height")) var pass2MinTextHeight: Double = 0.006
    @Option(name: .customLong("merge-iou")) var mergeIoU: Double = 0.60

    @Option(name: .customLong("ocr-revision"), help: "auto|3") var ocrRevision: String = "3"
    @Option(name: .customLong("lang-correction")) var langCorrection: OnOff = .on

    @Option(name: .customLong("block-presets"), help: "tight,normal,loose,columns") var blockPresets: String = ""
    @Option(name: .customLong("row-y-factor")) var rowYDeltaFactor: Double = 0.25
    @Option(name: .customLong("row-xgap-factor")) var rowXGapFactor: Double = 1.50
    @Option(name: .customLong("row-mode"), help: "lines|grouped") var rowMode: String = "lines"
    @Option(name: .customLong("columns-overlap-min")) var columnsOverlapMin: Double = 0.32
    @Option(name: .customLong("columns-gap-max")) var columnsGapMax: Double = 0.045
    @Option(name: .customLong("columns-para-gap")) var columnsParaGap: Double = 0.070

    @Option(name: .customLong("block-algo"), help: "adaptive|legacy") var blockAlgo: String = "adaptive"
    @Option(name: .customLong("block-vgap")) var blockVGapFactor: Double = 1.0
    @Option(name: .customLong("align-tol")) var alignTolFactor: Double = 0.7
    @Option(name: .customLong("para-gap-factor")) var paraGapFactor: Double = 1.8
    @Option(name: .customLong("kv-multiline")) var kvMultiline: OnOff = .on
    @Option(help: "vision|livetext|both") var engine: String = "vision"

    func validate() throws {
        guard ["manual", "enhance"].contains(preMode.lowercased()) else {
            throw ValidationError("--pre-mode は manual|enhance")
        }
        guard ["adaptive", "legacy"].contains(blockAlgo.lowercased()) else {
            throw ValidationError("--block-algo は adaptive|legacy")
        }
        guard ["vision", "livetext", "both"].contains(engine.lowercased()) else {
            throw ValidationError("--engine は vision|livetext|both")
        }
    }

    private static func csv(_ s: String) -> [String] {
        s.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    /// 旧 parseArgs の末尾と同じく、deskew / preprocess 未指定時は入力種別で決める。
    func makeOptions() -> CLIOptions {
        let inputPath = io.inputPath
        let inputIsPDF = isPDF(inputPath)
        return CLIOptions(
            inputPath: inputPath,
            outPath: io.out,
            lang: lang,
            format: format,
            minConfidence: minConfidence,
            useAltCandidates: altCandidates.value,
            altCandidatesCount: altCount,
            altConfidenceThreshold: altThreshold,
            parseForm: parseForm,
            pdfDPI: CGFloat(io.pdfDPI),
            granularity: granularity,
            keywords: Self.csv(keywords),
            deskew: deskew?.value ?? !inputIsPDF,
            kvLabels: Self.csv(kvLabels),
            kvMode: kvMode,
            kvMaxXGap: kvMaxXGap,
            kvMinYOverlap: kvMinYOverlap,
            kvMaxYGap: kvMaxYGap,
            preprocess: preprocess?.value ?? !inputIsPDF,
            preMode: preMode.lowercased(),
            preContrast: preContrast,
            preSharpness: preSharpness,
            preGamma: preGamma,
            preUnsharpRadius: preUnsharpRadius,
            preUnsharpIntensity: preUnsharpIntensity,
            twoPass: twoPass.value,
            pass1MinTextHeight: pass1MinTextHeight,
            pass2MinTextHeight: pass2MinTextHeight,
            mergeIoU: mergeIoU,
            ocrRevision: ocrRevision,
            langCorrection: langCorrection.value,
            blockPresets: blockPresets,
            rowYDeltaFactor: rowYDeltaFactor,
            rowXGapFactor: rowXGapFactor,
            rowMode: rowMode,
            columnsOverlapMin: columnsOverlapMin,
            columnsGapMax: columnsGapMax,
            columnsParaGap: columnsParaGap,
            blockAlgo: blockAlgo.lowercased(),
            blockVGapFactor: blockVGapFactor,
            alignTolFactor: alignTolFactor,
            paraGapFactor: paraGapFactor,
            kvMultiline: kvMultiline.value,
            engine: engine.lowercased()
        )
    }

    func run() async throws {
        try await runOCRPipeline(opts: makeOptions())
    }
}
