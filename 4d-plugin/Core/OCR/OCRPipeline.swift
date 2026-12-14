import Foundation
import Vision
import VisionKit
import NaturalLanguage
import AppKit
import PDFKit
import CoreImage
import CoreImage.CIFilterBuiltins

// OCR pipeline: the former top-level main body, moved unchanged into a function.
func runOCRPipeline(opts: CLIOptions) async throws {
    let input = opts.inputPath

    let rawPageImages: [CGImage]
    if isPDF(input) {
        rawPageImages = try renderPDFPages(path: input, dpi: opts.pdfDPI)
        if rawPageImages.isEmpty {
            throw NSError(domain: "visionOCR", code: 10, userInfo: [NSLocalizedDescriptionKey: "No pages rendered from PDF."])
        }
    } else {
        rawPageImages = [try readImageUpright(path: input)]
    }

    var pages: [OCRPageResult] = []
    pages.reserveCapacity(rawPageImages.count)

    // --parse-form 用に全ページのレイアウトKV結果を蓄積
    var formKVs: [KeyValuePair] = []

    for (pageIndex, rawImg) in rawPageImages.enumerated() {
        let usedImg: CGImage
        let docQuad: DocumentQuad?
        let docConf: Float?

        if opts.deskew {
            let r = try maybeDeskew(cgImage: rawImg)
            usedImg = r.image
            docQuad = r.quad
            docConf = r.confidence
        } else {
            usedImg = rawImg
            docQuad = nil
            docConf = nil
        }

        // 前処理画像 (幾何は不変なのでbboxは共通で使える)
        let preImg: CGImage? = opts.preprocess
            ? preprocessForOCR(cgImage: usedImg,
                               mode: opts.preMode,
                               contrast: opts.preContrast,
                               sharpness: opts.preSharpness,
                               gamma: opts.preGamma,
                               unsharpRadius: opts.preUnsharpRadius,
                               unsharpIntensity: opts.preUnsharpIntensity)
            : nil

        // フォームのラベル・キーワードを認識辞書に追加 (usesLanguageCorrection時に有効)
        let customWords = Array(Set(opts.kvLabels + opts.keywords))

        func runOCR(_ img: CGImage, minH: Double) throws -> [ObsLine] {
            try recognizeFull(cgImage: img,
                              lang: opts.lang,
                              minConfidence: opts.minConfidence,
                              minimumTextHeight: minH,
                              ocrRevision: opts.ocrRevision,
                              useAltCandidates: opts.useAltCandidates,
                              altCount: opts.altCandidatesCount,
                              altThreshold: opts.altConfidenceThreshold,
                              langCorrection: opts.langCorrection,
                              customWords: customWords)
        }

        let items: [ObsLine]
        if opts.engine == "livetext" {
            // ライブテキスト単独モード: Vision OCRはスキップ
            items = []
        } else if opts.twoPass, let pre = preImg {
            // 2パス (前処理あり): 前処理画像を主、生画像を副としてマージ。
            // 強めのコントラスト/アンシャープは細い日本語ストロークを壊すことがあり、
            // 画像によって前処理が裏目に出るため、両方を走らせて chooseBetter で良い方を採る。
            let passA = try runOCR(pre, minH: opts.pass2MinTextHeight)
            let passB = try runOCR(usedImg, minH: opts.pass2MinTextHeight)
            items = mergeObsLines(primary: passA, secondary: passB, iouThreshold: opts.mergeIoU)
        } else if opts.twoPass {
            // 2パス (前処理なし): minTextHeightを変えた従来動作
            let pass1 = try runOCR(usedImg, minH: opts.pass1MinTextHeight)
            let pass2 = try runOCR(usedImg, minH: opts.pass2MinTextHeight)
            items = mergeObsLines(primary: pass1, secondary: pass2, iouThreshold: opts.mergeIoU)
        } else {
            items = try runOCR(preImg ?? usedImg, minH: opts.pass1MinTextHeight)
        }

        // Build lines (always). If full: words+chars.
        var lines: [OCRLine] = items.map { it in
            if opts.granularity == .full {
                let words = wordBoxes(for: it.text, includeChars: true)
                return OCRLine(text: it.bestString, confidence: it.conf, bbox: RectN(it.bbox), words: words)
            } else {
                return OCRLine(text: it.bestString, confidence: it.conf, bbox: RectN(it.bbox), words: nil)
            }
        }

        // ライブテキスト補完: Visionが検出できなかった行 (縦書き等) をテキストのみ追加。
        // deskew/前処理を経ていない生画像の方がライブテキストとの相性が良いため rawImg を使う。
        if opts.engine == "livetext" || opts.engine == "both" {
            if #available(macOS 13.0, *) {
                // メインスレッドが塞がっている (4D の協調プロセスなど) と ImageAnalyzer が永久に待つため、先に確認する
                if await mainQueueResponds(within: 3) {
                    do {
                        let img = rawImg
                        let transcript = try await withTimeout(seconds: 30) {
                            try await liveTextTranscript(cgImage: img)
                        }
                        let supplemental = supplementalLiveTextLines(transcript: transcript, existing: lines)
                        lines.append(contentsOf: supplemental)
                    } catch {
                        emitWarning("Live Text analysis failed on page \(pageIndex + 1): \(error.localizedDescription)")
                    }
                } else {
                    emitWarning("Live Text skipped on page \(pageIndex + 1): main thread is busy (run in a preemptive worker)")
                }
            } else {
                emitWarning("--engine \(opts.engine) requires macOS 13.0 or later; falling back to vision only")
            }
        }

        let rowBlocks: [OCRRowBlock]? = (opts.granularity == .full) ? ((opts.rowMode.lowercased() == "grouped") ? buildRowBlocks(from: lines, yDeltaFactor: opts.rowYDeltaFactor, xGapFactor: opts.rowXGapFactor) : buildRowBlocksLines(from: lines)) : nil

        let fullText = lines.map(\.text).joined(separator: "\n")

        // ブロック生成: algo設定に応じて adaptive / legacy を選択
        func makeBlocks(vGap: Double, overlapMin: Double, alignTol: Double,
                        legacyOverlapMin: Double, legacyGapMax: Double, legacyParaGap: Double) -> [OCRBlock] {
            if opts.blockAlgo == "legacy" {
                return groupIntoBlocks(items, overlapMin: legacyOverlapMin, gapMax: legacyGapMax, paraGapThreshold: legacyParaGap)
            }
            return groupIntoBlocksAdaptive(items, overlapMin: overlapMin, vGapFactor: vGap,
                                           alignTolFactor: alignTol, paraGapFactor: opts.paraGapFactor)
        }

        let blocks: [OCRBlock]? = (opts.granularity == .full)
            ? makeBlocks(vGap: opts.blockVGapFactor, overlapMin: 0.20, alignTol: opts.alignTolFactor,
                         legacyOverlapMin: 0.15, legacyGapMax: 0.040, legacyParaGap: 0.060)
            : nil

        let presetNames = parsePresetList(opts.blockPresets)
        let wantAllPresets = presetNames.isEmpty

        func candidate(_ name: String, vGap: Double, overlapMin: Double, alignTol: Double,
                       legacyOverlapMin: Double, legacyGapMax: Double, legacyParaGap: Double) -> OCRBlockCandidate? {
            guard wantAllPresets || presetNames.contains(name) else { return nil }
            let blk = makeBlocks(vGap: vGap, overlapMin: overlapMin, alignTol: alignTol,
                                 legacyOverlapMin: legacyOverlapMin, legacyGapMax: legacyGapMax, legacyParaGap: legacyParaGap)
            let isLegacy = (opts.blockAlgo == "legacy")
            return OCRBlockCandidate(name: name, algo: opts.blockAlgo,
                                     overlapMin: isLegacy ? legacyOverlapMin : overlapMin,
                                     gapMax: legacyGapMax,
                                     paraGapThreshold: legacyParaGap,
                                     vGapFactor: isLegacy ? nil : vGap,
                                     alignTolFactor: isLegacy ? nil : alignTol,
                                     blocks: blk)
        }

        let blockCandidates: [OCRBlockCandidate]? = (opts.granularity == .full) ? [
            candidate("tight",   vGap: 0.6, overlapMin: 0.30, alignTol: 0.45,
                      legacyOverlapMin: 0.22, legacyGapMax: 0.028, legacyParaGap: 0.045),
            candidate("normal",  vGap: opts.blockVGapFactor, overlapMin: 0.20, alignTol: opts.alignTolFactor,
                      legacyOverlapMin: 0.15, legacyGapMax: 0.040, legacyParaGap: 0.060),
            candidate("loose",   vGap: 1.6, overlapMin: 0.12, alignTol: 0.9,
                      legacyOverlapMin: 0.10, legacyGapMax: 0.060, legacyParaGap: 0.085),
            candidate("columns", vGap: 0.9, overlapMin: 0.35, alignTol: 0.35,
                      legacyOverlapMin: opts.columnsOverlapMin, legacyGapMax: opts.columnsGapMax, legacyParaGap: opts.columnsParaGap)
        ].compactMap { $0 } : nil

        let hits: [KeywordHit]? = (opts.granularity == .full) ? findKeywordHits(pageIndex: pageIndex, items: items, keywords: opts.keywords) : nil
        let kvs: [KeyValuePair]? = (opts.granularity == .full && !opts.kvLabels.isEmpty)
            ? extractKeyValues(pageIndex: pageIndex, lines: lines, labels: opts.kvLabels, mode: opts.kvMode,
                               maxXGap: opts.kvMaxXGap, minYOverlap: opts.kvMinYOverlap, maxYGap: opts.kvMaxYGap,
                               multiline: opts.kvMultiline)
            : nil

        // --parse-form: 既定ラベル + ユーザー指定ラベルでレイアウトKV抽出を行い、
        // フォームパーサーの入力として蓄積する (granularityに関係なく実行)
        if opts.parseForm {
            let formLabels = Array(Set(defaultFormLabels + opts.kvLabels))
            let fkv = extractKeyValues(pageIndex: pageIndex, lines: lines, labels: formLabels, mode: .rightThenBelow,
                                       maxXGap: opts.kvMaxXGap, minYOverlap: opts.kvMinYOverlap, maxYGap: opts.kvMaxYGap,
                                       multiline: opts.kvMultiline)
            formKVs.append(contentsOf: fkv)
        }

        pages.append(OCRPageResult(
            pageIndex: pageIndex,
            fullText: fullText,
            lines: lines,
            blocks: blocks,
            blockCandidates: blockCandidates,
            rowBlocks: rowBlocks,
            keywordHits: hits,
            keyValues: kvs,
            documentQuad: docQuad,
            documentConfidence: docConf
        ))
    }

    let allText = pages.map(\.fullText).joined(separator: "\n")
    let form = opts.parseForm ? parseForm(from: allText, keyValues: formKVs) : nil
    try writeOutput(options: opts, pages: pages, form: form)
}
