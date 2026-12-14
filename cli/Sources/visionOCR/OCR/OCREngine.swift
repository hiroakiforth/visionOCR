import Foundation
import Vision
import VisionKit
import NaturalLanguage
import AppKit
import PDFKit
import CoreImage
import CoreImage.CIFilterBuiltins

// MARK: - Deskew (document segmentation + perspective correction)
//
// NOTE:
// VNDetectDocumentSegmentationRequest returns VNRectangleObservation results (corner points of the document quad).
// Some properties like qualityLevel/maximumObservations are for VNDetectRectanglesRequest, not this request.

let ciContext = CIContext(options: nil)

func detectDocumentQuad(cgImage: CGImage) throws -> VNRectangleObservation? {
    let req = VNDetectDocumentSegmentationRequest()
    let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
    try handler.perform([req])
    return req.results?.first as? VNRectangleObservation
}

func perspectiveCorrect(cgImage: CGImage, docObs: VNRectangleObservation) -> CGImage? {
    let w = CGFloat(cgImage.width)
    let h = CGFloat(cgImage.height)

    // Vision normalized points are (0..1) with origin at bottom-left.
    func denorm(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * w, y: p.y * h) }

    let tl = denorm(docObs.topLeft)
    let tr = denorm(docObs.topRight)
    let br = denorm(docObs.bottomRight)
    let bl = denorm(docObs.bottomLeft)

    let input = CIImage(cgImage: cgImage)
    let f = CIFilter.perspectiveCorrection()
    f.inputImage = input
    f.topLeft = tl
    f.topRight = tr
    f.bottomRight = br
    f.bottomLeft = bl

    guard let out = f.outputImage else { return nil }
    let cropped = out.cropped(to: out.extent)
    return ciContext.createCGImage(cropped, from: cropped.extent)
}

// 正規化座標でのquad面積 (shoelace formula)
func quadArea(_ obs: VNRectangleObservation) -> Double {
    let pts = [obs.topLeft, obs.topRight, obs.bottomRight, obs.bottomLeft]
    var s = 0.0
    for i in 0..<4 {
        let a = pts[i]
        let b = pts[(i + 1) % 4]
        s += Double(a.x) * Double(b.y) - Double(b.x) * Double(a.y)
    }
    return abs(s) / 2.0
}

func maybeDeskew(cgImage: CGImage,
                 minQuadConfidence: Float = 0.70,
                 minQuadArea: Double = 0.30,
                 maxQuadArea: Double = 0.98) throws -> (image: CGImage, quad: DocumentQuad?, confidence: Float?) {
    guard let obs = try detectDocumentQuad(cgImage: cgImage) else {
        return (cgImage, nil, nil)
    }
    let quad = DocumentQuad(
        topLeft: PointN(obs.topLeft),
        topRight: PointN(obs.topRight),
        bottomRight: PointN(obs.bottomRight),
        bottomLeft: PointN(obs.bottomLeft)
    )
    let conf = obs.confidence
    let area = quadArea(obs)

    // 誤検出時の透視補正はダメージが大きいため、
    //  - 低confidence
    //  - quadが小さすぎる (書類以外の矩形を拾った可能性)
    //  - quadがほぼ画像全体 (補正不要)
    // の場合は quad を報告するだけで補正はスキップする
    if conf < minQuadConfidence || area < minQuadArea || area > maxQuadArea {
        return (cgImage, quad, conf)
    }

    if let corrected = perspectiveCorrect(cgImage: cgImage, docObs: obs) {
        return (corrected, quad, conf)
    }
    return (cgImage, quad, conf)
}


// MARK: - OCR preprocessing (Core Image)
//
// This pipeline aims to approach macOS "Live Text" quality by improving input image:
//  - Grayscale + contrast boost
//  - Gamma adjustment
//  - Sharpen (luminance) + unsharp mask
// Notes:
//  - Keep it gentle to avoid destroying thin strokes (especially Japanese).
//  - Works best on scanned documents / screenshots.
//  - Bounding boxes are still correct because OCR runs on the processed image.

func preprocessForOCR(cgImage: CGImage,
                      mode: String,
                      contrast: Double,
                      sharpness: Double,
                      gamma: Double,
                      unsharpRadius: Double,
                      unsharpIntensity: Double) -> CGImage? {
    let input = CIImage(cgImage: cgImage)

    // "enhance": 書類向けに調整済みのApple製フィルタ (macOS 10.15+)。
    // 手組みパイプラインより日本語の細いストロークに対して安全なことが多い。
    if mode == "enhance" {
        let f = CIFilter.documentEnhancer()
        f.inputImage = input
        f.amount = 1.0
        guard let out = f.outputImage else { return nil }
        let cropped = out.cropped(to: out.extent)
        return ciContext.createCGImage(cropped, from: cropped.extent)
    }

    // "manual" pipeline:
    // 1) Convert to grayscale-ish (saturation 0) + contrast
    let step1 = input.applyingFilter("CIColorControls", parameters: [
        kCIInputSaturationKey: 0.0,
        kCIInputContrastKey: contrast,
        kCIInputBrightnessKey: 0.0
    ])

    // 2) Gamma
    let step2 = step1.applyingFilter("CIGammaAdjust", parameters: [
        "inputPower": gamma
    ])

    // 3) Luminance sharpen
    let step3 = step2.applyingFilter("CISharpenLuminance", parameters: [
        kCIInputSharpnessKey: sharpness
    ])

    // 4) Unsharp mask for edge definition
    let step4 = step3.applyingFilter("CIUnsharpMask", parameters: [
        kCIInputRadiusKey: unsharpRadius,
        kCIInputIntensityKey: unsharpIntensity
    ])

    // Render
    let out = step4.cropped(to: input.extent)
    return ciContext.createCGImage(out, from: out.extent)
}

// MARK: - Vision OCR


struct ObsLine {
    let text: VNRecognizedText
    let obs: VNRecognizedTextObservation
    let bestString: String
    let conf: Float
    let bbox: CGRect // normalized (0..1)
}



func iou(_ a: CGRect, _ b: CGRect) -> Double {
    let inter = a.intersection(b)
    if inter.isNull || inter.width <= 0 || inter.height <= 0 { return 0.0 }
    let interArea = Double(inter.width * inter.height)
    let unionArea = Double(a.width * a.height + b.width * b.height) - interArea
    return unionArea <= 0 ? 0.0 : interArea / unionArea
}

func overlapMinArea(_ a: CGRect, _ b: CGRect) -> Double {
    let inter = a.intersection(b)
    if inter.isNull || inter.width <= 0 || inter.height <= 0 { return 0.0 }
    let interArea = Double(inter.width * inter.height)
    let minArea = Double(min(a.width * a.height, b.width * b.height))
    return minArea <= 0 ? 0.0 : interArea / minArea
}

private func _stripAllSpacesLocal(_ s: String) -> String {
    var out = ""
    out.reserveCapacity(s.count)
    var i = s.startIndex
    while i < s.endIndex {
        let ch = s[i]
        if ch == "\u{3000}" || ch.isWhitespace {
            i = s.index(after: i)
            continue
        }
        out.append(ch)
        i = s.index(after: i)
    }
    return out
}

func normalizedForCompare(_ s: String) -> String {
    let noSpace = _stripAllSpacesLocal(s)
    return noSpace.replacingOccurrences(of: "：", with: ":")
}

func japaneseCharScore(_ s: String) -> Double {
    if s.isEmpty { return -1e9 }
    let t = normalizedForCompare(s)
    if t.isEmpty { return -1e9 }

    var cjk = 0
    var hira = 0
    var kata = 0
    var digit = 0
    var latin = 0
    var symbol = 0
    var garbage = 0

    for scalar in t.unicodeScalars {
        let v = scalar.value
        switch v {
        case 0x3040...0x309F: hira += 1
        case 0x30A0...0x30FF: kata += 1
        case 0x4E00...0x9FFF: cjk += 1
        case 0x3400...0x4DBF: cjk += 1
        case 0x0030...0x0039: digit += 1
        case 0x0041...0x007A: latin += 1
        case 0xFF10...0xFF19: digit += 1
        case 0xFF21...0xFF3A, 0xFF41...0xFF5A: latin += 1
        default:
            if v == 0xFFFD || v == 0x003F { garbage += 1 }
            else { symbol += 1 }
        }
    }

    let total = max(1, t.unicodeScalars.count)
    let jp = Double(cjk + hira + kata)
    let d = Double(digit)
    let l = Double(latin)
    let sym = Double(symbol)
    let gar = Double(garbage)

    var score = 0.0
    score += (jp / Double(total)) * 2.0
    score += (d / Double(total)) * 0.6
    score += (l / Double(total)) * 0.4
    score -= (sym / Double(total)) * 0.8
    score -= gar * 1.5
    score += min(0.6, Double(t.count) / 40.0)
    return score
}

func stringSimilarity(_ a: String, _ b: String) -> Double {
    let s1 = Array(normalizedForCompare(a))
    let s2 = Array(normalizedForCompare(b))
    if s1.isEmpty && s2.isEmpty { return 1.0 }
    if s1.isEmpty || s2.isEmpty { return 0.0 }

    let n = s1.count
    let m = s2.count

    if n > 120 || m > 120 {
        let t1 = String(s1)
        let t2 = String(s2)
        if t1.contains(t2) || t2.contains(t1) { return 0.85 }
        return 0.2
    }

    var prev = Array(0...m)
    var cur = Array(repeating: 0, count: m + 1)

    for i in 1...n {
        cur[0] = i
        for j in 1...m {
            let cost = (s1[i-1] == s2[j-1]) ? 0 : 1
            let a1 = prev[j] + 1
            let a2 = cur[j-1] + 1
            let a3 = prev[j-1] + cost
            cur[j] = min(a1, min(a2, a3))
        }
        prev = cur
    }

    let dist = prev[m]
    let maxLen = max(n, m)
    return 1.0 - Double(dist) / Double(maxLen)
}

func chooseBetter(primary p: ObsLine, secondary s: ObsLine) -> ObsLine {
    let pn = normalizedForCompare(p.bestString)
    let sn = normalizedForCompare(s.bestString)

    if !pn.isEmpty && !sn.isEmpty {
        if pn.contains(sn) && pn.count >= sn.count { return p }
        if sn.contains(pn) && sn.count >= pn.count { return s }
    }

    let pScore = Double(p.conf) * 0.65 + japaneseCharScore(p.bestString) * 0.35
    let sScore = Double(s.conf) * 0.65 + japaneseCharScore(s.bestString) * 0.35

    if abs(pScore - sScore) < 0.03 {
        let sim = stringSimilarity(p.bestString, s.bestString)
        if sim < 0.55 {
            return (japaneseCharScore(s.bestString) > japaneseCharScore(p.bestString)) ? s : p
        }
        return (sn.count > pn.count) ? s : p
    }

    return (sScore > pScore) ? s : p
}

func mergeObsLines(primary: [ObsLine], secondary: [ObsLine], iouThreshold: Double) -> [ObsLine] {
    var out = primary
    let coverThreshold = max(0.75, iouThreshold)

    for s in secondary {
        var bestIdx: Int? = nil
        var bestOverlap = 0.0

        for i in 0..<out.count {
            let p = out[i]
            let ov = max(iou(p.bbox, s.bbox), overlapMinArea(p.bbox, s.bbox))
            if ov > bestOverlap {
                bestOverlap = ov
                bestIdx = i
            }
        }

        if let bi = bestIdx, (bestOverlap >= iouThreshold || bestOverlap >= coverThreshold) {
            out[bi] = chooseBetter(primary: out[bi], secondary: s)
        } else {
            out.append(s)
        }
    }

    return out
}


func parseLangList(_ s: String) -> [String] {
    let parts = s.split(whereSeparator: { $0 == "," || $0 == " " || $0 == ";" })
    let langs = parts.map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    return langs.isEmpty ? ["ja-JP", "en-US"] : langs
}

func nlpLanguageScore(_ text: String, preferred: [String]) -> Double {
    if text.isEmpty { return -0.2 }
    let rec = NLLanguageRecognizer()
    rec.processString(text)
    if let lang = rec.dominantLanguage {
        let code: String
        switch lang {
        case .japanese: code = "ja"
        case .english: code = "en"
        default: code = lang.rawValue
        }
        if preferred.contains(where: { $0.lowercased().hasPrefix(code) }) { return 0.15 }
        return -0.10
    }
    return 0.0
}

func candidateScore(text: String, confidence: Float, preferredLangs: [String]) -> Double {
    let conf = Double(confidence)
    let jp = japaneseCharScore(text)
    let nlp = nlpLanguageScore(text, preferred: preferredLangs)
    return conf * 0.70 + jp * 0.25 + nlp * 0.05
}

func chooseRecognizedText(observation: VNRecognizedTextObservation,
                          preferredLangs: [String],
                          useAltCandidates: Bool,
                          altCount: Int,
                          altThreshold: Float) -> VNRecognizedText? {
    guard let first = observation.topCandidates(1).first else { return nil }
    if !useAltCandidates || first.confidence >= altThreshold { return first }
    let cands = observation.topCandidates(max(1, altCount))
    var best = first
    var bestScore = candidateScore(text: best.string, confidence: best.confidence, preferredLangs: preferredLangs)
    for c in cands.dropFirst() {
        let sc = candidateScore(text: c.string, confidence: c.confidence, preferredLangs: preferredLangs)
        if sc > bestScore {
            bestScore = sc
            best = c
        }
    }
    return best
}

func recognizeFull(cgImage: CGImage, lang: String, minConfidence: Float, minimumTextHeight: Double, ocrRevision: String, useAltCandidates: Bool, altCount: Int, altThreshold: Float, langCorrection: Bool, customWords: [String]) throws -> [ObsLine] {
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.usesLanguageCorrection = langCorrection
    let preferredLangs = parseLangList(lang)
    request.recognitionLanguages = preferredLangs
    request.minimumTextHeight = Float(minimumTextHeight)

    // ドメイン固有語 (フォームのラベル等) を辞書に追加。
    // usesLanguageCorrection が true のときのみ有効。
    if langCorrection && !customWords.isEmpty {
        request.customWords = customWords
    }

    // Force newer Vision revision for better Japanese OCR if available.
    // "auto" のときは request.revision を設定しない (OSが選択)。
    if ocrRevision == "3" {
        if #available(macOS 13.0, *) {
            request.revision = VNRecognizeTextRequestRevision3
        }
    }
    if #available(macOS 13.0, *) {
        // 日英混在文書で言語を行ごとに自動判定 (recognitionLanguages はヒントとして機能)
        request.automaticallyDetectsLanguage = true
    }

    let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
    try handler.perform([request])

    let observations: [VNRecognizedTextObservation] = request.results ?? []
    var out: [ObsLine] = []
    out.reserveCapacity(observations.count)

    for obs in observations {
        // 第1候補の信頼度が低いとき、代替候補を日本語文字スコア + NLP言語判定で再評価する。
        // 「口/ロ」「一/ー」「力/カ」等の誤認識は第2・第3候補が正しいことが多い。
        guard let chosen = chooseRecognizedText(observation: obs,
                                                preferredLangs: preferredLangs,
                                                useAltCandidates: useAltCandidates,
                                                altCount: altCount,
                                                altThreshold: altThreshold) else { continue }
        if chosen.confidence < minConfidence { continue }
        // ObsLine.text に選択した候補を入れることで、後段の word/char bbox も選択候補と整合する
        out.append(ObsLine(text: chosen, obs: obs, bestString: chosen.string, conf: chosen.confidence, bbox: obs.boundingBox))
    }
    return out
}

func sliceChars(vnText: VNRecognizedText, range: Range<String.Index>) -> [OCRChar] {
    let s = vnText.string
    var out: [OCRChar] = []
    out.reserveCapacity(s.distance(from: range.lowerBound, to: range.upperBound))

    var idx = range.lowerBound
    while idx < range.upperBound {
        let next = s.index(after: idx)
        let ch = String(s[idx..<next])
        if let rectObs = try? vnText.boundingBox(for: idx..<next) {
            out.append(OCRChar(ch: ch, confidence: vnText.confidence, bbox: RectN(rectObs.boundingBox)))
        }
        idx = next
    }
    return out
}

enum CharClass: Int { case digit, latin, other }
func charClass(_ c: Character) -> CharClass {
    if c.isNumber { return .digit }
    // A-Z / a-z のみ (旧実装は 0x5B-0x60 の記号 [ \ ] ^ _ ` を含んでいた)
    if let v = c.unicodeScalars.first?.value,
       (v >= 0x0041 && v <= 0x005A) || (v >= 0x0061 && v <= 0x007A) { return .latin }
    return .other
}

func wordBoxes(for vnText: VNRecognizedText, includeChars: Bool) -> [OCRWord] {
    let s = vnText.string
    let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty { return [] }

    // If whitespace exists, split by whitespace.
    if s.rangeOfCharacter(from: .whitespacesAndNewlines) != nil {
        var words: [OCRWord] = []
        var cursor = s.startIndex

        func flush(_ start: String.Index, _ end: String.Index) {
            if start >= end { return }
            let w = String(s[start..<end])
            guard !w.isEmpty else { return }
            if let rectObs = try? vnText.boundingBox(for: start..<end) {
                let rect = rectObs.boundingBox
                let chars = includeChars ? sliceChars(vnText: vnText, range: start..<end) : nil
                words.append(OCRWord(text: w, confidence: vnText.confidence, bbox: RectN(rect), chars: chars))
            }
        }

        while cursor < s.endIndex {
            while cursor < s.endIndex, s[cursor].isWhitespace || s[cursor].isNewline {
                cursor = s.index(after: cursor)
            }
            if cursor >= s.endIndex { break }
            let start = cursor
            while cursor < s.endIndex, !(s[cursor].isWhitespace || s[cursor].isNewline) {
                cursor = s.index(after: cursor)
            }
            flush(start, cursor)
        }
        return words
    }

    // No spaces: chunk by character class boundaries (rough but practical for forms).
    var words: [OCRWord] = []
    var start = s.startIndex
    var prevClass = charClass(s[start])

    func addWordRange(_ range: Range<String.Index>) {
        let w = String(s[range])
        guard !w.isEmpty else { return }
        if let rectObs = try? vnText.boundingBox(for: range) {
            let rect = rectObs.boundingBox
            let chars = includeChars ? sliceChars(vnText: vnText, range: range) : nil
            words.append(OCRWord(text: w, confidence: vnText.confidence, bbox: RectN(rect), chars: chars))
        }
    }

    var i = s.index(after: start)
    while i <= s.endIndex {
        if i == s.endIndex {
            addWordRange(start..<i)
            break
        }
        let cls = charClass(s[i])
        if cls != prevClass {
            addWordRange(start..<i)
            start = i
            prevClass = cls
        }
        i = s.index(after: i)
    }
    return words
}

// MARK: - Live Text engine (VisionKit ImageAnalyzer)
//
// VNRecognizeTextRequest は日本語の縦書きに対応していない (Revision 3でも同様)。
// macOSプレビューの「ライブテキスト」は VisionKit の ImageAnalyzer という別エンジンで、
// こちらは縦書きを認識できる。ただし公開APIは全文 (transcript) のみで、
// 行ごとのbounding boxは取得できない。
// そのため "both" モードでは、Visionの結果 (bbox付き) をベースに、
// Visionが検出できなかった行だけをテキストのみで補完する (source: "livetext")。
// 注意: ライブテキスト機能はApple Silicon搭載機でのみ動作する。
//
// 呼び出しはトップレベル await で行う (main.swiftのトップレベルコードはasync対応)。
// セマフォでメインスレッドをブロックすると ImageAnalyzer が内部でメインスレッドに
// ディスパッチする処理と衝突してデッドロックするため、絶対に行わないこと。

// タイムアウト付き実行: Live Textが応答しない環境でもプロセスが固まらないようにする。
// 注意: TaskGroup を使うと、キャンセルに反応しない処理 (メインスレッド待ちの ImageAnalyzer など) の
// 終了をグループが待ち続けてしまい、タイムアウトしても戻らない。そのため continuation で
// 「先に終わった方」だけを採用し、取り残した処理は放置 (キャンセル要求のみ) する。
private final class TimeoutOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func claim() -> Bool { lock.lock(); defer { lock.unlock() }; if done { return false }; done = true; return true }
}

func withTimeout<T: Sendable>(seconds: Double, _ body: @escaping @Sendable () async throws -> T) async throws -> T {
    try await withCheckedThrowingContinuation { (cont: CheckedContinuation<T, Error>) in
        let once = TimeoutOnce()
        let work = Task.detached {
            do {
                let v = try await body()
                if once.claim() { cont.resume(returning: v) }
            } catch {
                if once.claim() { cont.resume(throwing: error) }
            }
        }
        Task.detached {
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            if once.claim() {
                work.cancel()
                cont.resume(throwing: NSError(domain: "visionOCR", code: 10,
                    userInfo: [NSLocalizedDescriptionKey: "Live Text analysis timed out after \(Int(seconds))s"]))
            }
        }
    }
}

// メインスレッド (メインキュー) が処理を受け付けるか確かめる。
// ImageAnalyzer は内部でメインスレッドを使うので、ここが応答しないなら Live Text は必ず固まる。
func mainQueueResponds(within seconds: Double) async -> Bool {
    do {
        _ = try await withTimeout(seconds: seconds) { () async -> Bool in
            await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
                DispatchQueue.main.async { c.resume(returning: true) }
            }
        }
        return true
    } catch {
        return false
    }
}

// 警告の出力先。CLI は標準エラーのみ。4D プラグインは warningSink を設定して結果の warnings に入れる。
nonisolated(unsafe) var warningSink: ((String) -> Void)? = nil
func emitWarning(_ msg: String) {
    fputs("warning: \(msg)\n", stderr)
    warningSink?(msg)
}

@available(macOS 13.0, *)
func liveTextTranscript(cgImage: CGImage) async throws -> String {
    let analyzer = ImageAnalyzer()
    let config = ImageAnalyzer.Configuration([.text])
    let nsImage = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
    let analysis = try await analyzer.analyze(nsImage, orientation: .up, configuration: config)
    return analysis.transcript
}

// transcriptを行に分解し、Visionが既に検出している行と重複しないものだけを返す
func supplementalLiveTextLines(transcript: String, existing: [OCRLine]) -> [OCRLine] {
    var out: [OCRLine] = []
    let tLines = transcript
        .split(separator: "\n", omittingEmptySubsequences: true)
        .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }

    for t in tLines {
        let tn = normalizedForCompare(t)
        if tn.isEmpty { continue }
        // Vision側に類似行があれば重複とみなしてスキップ
        let isDuplicate = existing.contains { line in
            let ln = normalizedForCompare(line.text)
            if ln.isEmpty { return false }
            if ln == tn { return true }
            if ln.count >= 4 && tn.contains(ln) { return true }
            if tn.count >= 4 && ln.contains(tn) { return true }
            return stringSimilarity(line.text, t) >= 0.80
        }
        if isDuplicate { continue }
        out.append(OCRLine(text: t, confidence: -1, bbox: RectN(CGRect.zero), words: nil, source: "livetext"))
    }
    return out
}


// MARK: - Grouping into blocks/paragraphs (layout clustering)

func unionRects(_ rects: [CGRect]) -> CGRect {
    rects.reduce(CGRect.null) { $0.union($1) }
}

func groupIntoBlocks(_ items: [ObsLine]) -> [OCRBlock] {
    // default (balanced) parameters
    groupIntoBlocks(items, overlapMin: 0.15, gapMax: 0.04, paraGapThreshold: 0.06)
}

func groupIntoBlocks(_ items: [ObsLine], overlapMin: Double, gapMax: Double, paraGapThreshold: Double) -> [OCRBlock] {
    let sorted = items.sorted {
        let ay = $0.bbox.maxY
        let by = $1.bbox.maxY
        if abs(ay - by) > 0.002 { return ay > by }
        return $0.bbox.minX < $1.bbox.minX
    }

    struct Cluster { var lines: [ObsLine] }
    var clusters: [Cluster] = []

    func hOverlap(_ a: CGRect, _ b: CGRect) -> Double {
        let inter = max(0.0, Double(min(a.maxX, b.maxX) - max(a.minX, b.minX)))
        let uni = Double(max(a.maxX, b.maxX) - min(a.minX, b.minX))
        return uni == 0 ? 0 : inter / uni
    }
    func vGap(_ a: CGRect, _ b: CGRect) -> Double {
        // gap when a above b
        max(0.0, Double(a.minY - b.maxY))
    }

    for item in sorted {
        var bestIdx: Int? = nil
        var bestScore: Double = -1e9

        for (ci, c) in clusters.enumerated() {
            guard let last = c.lines.last else { continue }
            let overlap = hOverlap(last.bbox, item.bbox)
            let gap = vGap(last.bbox, item.bbox)
            if overlap > overlapMin && gap < gapMax {
                let score = overlap * 2.0 - gap
                if score > bestScore {
                    bestScore = score
                    bestIdx = ci
                }
            }
        }

        if let bi = bestIdx {
            clusters[bi].lines.append(item)
        } else {
            clusters.append(Cluster(lines: [item]))
        }
    }

    var blocks: [OCRBlock] = []
    blocks.reserveCapacity(clusters.count)

    for (bIndex, cl) in clusters.enumerated() {
        let blockLines = cl.lines.sorted {
            let ay = $0.bbox.maxY
            let by = $1.bbox.maxY
            if abs(ay - by) > 0.002 { return ay > by }
            return $0.bbox.minX < $1.bbox.minX
        }

        // paragraph grouping inside a block
        var paras: [[ObsLine]] = []
        var current: [ObsLine] = []

        func paraGap(_ prev: CGRect, _ next: CGRect) -> Double {
            max(0.0, Double(prev.minY - next.maxY))
        }

        for line in blockLines {
            if current.isEmpty {
                current = [line]
                continue
            }
            let prev = current.last!.bbox
            let gap = paraGap(prev, line.bbox)
            if gap > paraGapThreshold {
                paras.append(current)
                current = [line]
            } else {
                current.append(line)
            }
        }
        if !current.isEmpty { paras.append(current) }

        var paraObjs: [OCRParagraph] = []
        paraObjs.reserveCapacity(paras.count)

        for (pIndex, pLines) in paras.enumerated() {
            let ocrLines = pLines.map { ol in
                OCRLine(text: ol.bestString, confidence: ol.conf, bbox: RectN(ol.bbox), words: nil)
            }
            let paraBox = RectN(unionRects(pLines.map { $0.bbox }))
            paraObjs.append(OCRParagraph(index: pIndex, bbox: paraBox, text: (ocrLines).map(\.text).joined(separator: "\n"), lines: ocrLines))
        }

        let blockBox = RectN(unionRects(blockLines.map { $0.bbox }))
        blocks.append(OCRBlock(index: bIndex, bbox: blockBox, text: (paraObjs).map(\.text).joined(separator: "\n\n"), paragraphs: paraObjs))
    }

    return blocks
}


// MARK: - Adaptive block grouping (union-find, line-height relative)
//
// legacy の問題点:
//  - 「クラスタの最後の行」としか比較しないため、行の処理順に結果が依存する
//  - しきい値が固定の正規化座標値のため、dpi・文字サイズで結果が大きく変わる
//  - 横の関係を「重なり率」でしか見ないため、段落末尾の短い行 (幅が大きく違う行)
//    が同じブロックに入らないことがある
// adaptive の改善:
//  - しきい値を行高 (ページ内中央値) 相対で決定 → 解像度・文字サイズに対して安定
//  - 「重なり率」に加えて「左端/右端そろえ」を許容 → 箇条書き・段落・表の列に強い
//  - Union-Find による対称なクラスタリング → 順序非依存で、離れた行同士も
//    中間の行を介して正しく同一ブロックに連結される

struct UnionFind {
    private var parent: [Int]
    init(_ n: Int) { parent = Array(0..<n) }
    mutating func find(_ x: Int) -> Int {
        var root = x
        while parent[root] != root { root = parent[root] }
        var cur = x
        while parent[cur] != root { let next = parent[cur]; parent[cur] = root; cur = next }
        return root
    }
    mutating func union(_ a: Int, _ b: Int) {
        let ra = find(a)
        let rb = find(b)
        if ra != rb { parent[ra] = rb }
    }
}

func hOverlapRatio(_ a: CGRect, _ b: CGRect) -> Double {
    let inter = max(0.0, Double(min(a.maxX, b.maxX) - max(a.minX, b.minX)))
    let uni = Double(max(a.maxX, b.maxX) - min(a.minX, b.minX))
    return uni == 0 ? 0 : inter / uni
}

func groupIntoBlocksAdaptive(_ items: [ObsLine],
                             overlapMin: Double,
                             vGapFactor: Double,
                             alignTolFactor: Double,
                             paraGapFactor: Double) -> [OCRBlock] {
    if items.isEmpty { return [] }

    let n = items.count
    let heights = items.map { Double($0.bbox.height) }.sorted()
    let medH = max(1e-6, heights[heights.count / 2])

    var uf = UnionFind(n)
    for i in 0..<n {
        for j in (i + 1)..<n {
            let a = items[i].bbox
            let b = items[j].bbox

            // 縦ギャップ (重なっていれば0)。行高相対のしきい値で判定。
            let gap = max(0.0, Double(max(a.minY, b.minY) - min(a.maxY, b.maxY)))
            let hRef = max(medH, min(Double(a.height), Double(b.height)))
            if gap > hRef * vGapFactor { continue }

            // 横の関係: 重なり率、または左端/右端そろえ (段落末尾の短い行を救済)
            let hov = hOverlapRatio(a, b)
            let alignTol = medH * alignTolFactor
            let leftAligned = abs(Double(a.minX - b.minX)) <= alignTol
            let rightAligned = abs(Double(a.maxX - b.maxX)) <= alignTol
            if hov >= overlapMin || ((leftAligned || rightAligned) && hov > 0.0) {
                uf.union(i, j)
            }
        }
    }

    var groups: [Int: [ObsLine]] = [:]
    for k in 0..<n {
        groups[uf.find(k), default: []].append(items[k])
    }

    func sortTopDown(_ ls: [ObsLine]) -> [ObsLine] {
        ls.sorted {
            if abs(Double($0.bbox.maxY - $1.bbox.maxY)) > medH * 0.35 { return $0.bbox.maxY > $1.bbox.maxY }
            return $0.bbox.minX < $1.bbox.minX
        }
    }

    // ブロック自体も 上→下、左→右 の読み順に並べる
    let orderedGroups = groups.values
        .map(sortTopDown)
        .sorted { ga, gb in
            let ra = unionRects(ga.map { $0.bbox })
            let rb = unionRects(gb.map { $0.bbox })
            if abs(Double(ra.maxY - rb.maxY)) > medH { return ra.maxY > rb.maxY }
            return ra.minX < rb.minX
        }

    var blocks: [OCRBlock] = []
    blocks.reserveCapacity(orderedGroups.count)

    for (bIndex, blockLines) in orderedGroups.enumerated() {
        // 段落分割: ブロック内の行間ギャップの中央値を基準にした適応しきい値。
        // 「そのブロックの通常の行間」より明確に広い箇所だけを段落境界とみなす。
        var gaps: [Double] = []
        for k in 1..<blockLines.count {
            gaps.append(max(0.0, Double(blockLines[k - 1].bbox.minY - blockLines[k].bbox.maxY)))
        }
        let positive = gaps.filter { $0 > 0 }.sorted()
        let medGap = positive.isEmpty ? medH * 0.35 : positive[positive.count / 2]
        let splitThreshold = max(medGap * paraGapFactor, medH * 0.9)

        var paras: [[ObsLine]] = []
        var current: [ObsLine] = []
        for (k, line) in blockLines.enumerated() {
            if current.isEmpty { current = [line]; continue }
            let gap = max(0.0, Double(blockLines[k - 1].bbox.minY - line.bbox.maxY))
            if gap > splitThreshold {
                paras.append(current)
                current = [line]
            } else {
                current.append(line)
            }
        }
        if !current.isEmpty { paras.append(current) }

        var paraObjs: [OCRParagraph] = []
        paraObjs.reserveCapacity(paras.count)
        for (pIndex, pLines) in paras.enumerated() {
            let ocrLines = pLines.map { ol in
                OCRLine(text: ol.bestString, confidence: ol.conf, bbox: RectN(ol.bbox), words: nil)
            }
            let paraBox = RectN(unionRects(pLines.map { $0.bbox }))
            paraObjs.append(OCRParagraph(index: pIndex, bbox: paraBox, text: ocrLines.map { $0.text }.joined(separator: "\n"), lines: ocrLines))
        }

        let blockBox = RectN(unionRects(blockLines.map { $0.bbox }))
        blocks.append(OCRBlock(index: bIndex, bbox: blockBox, text: paraObjs.map { $0.text }.joined(separator: "\n\n"), paragraphs: paraObjs))
    }

    return blocks
}


// MARK: - Text normalization for robust matching (space-insensitive)
//
// Many OCR results contain extra half-width/full-width spaces.
// For keyword matching and label detection, we normalize strings by removing:
//  - ASCII spaces, tabs, newlines
//  - full-width space U+3000
//
// We also build an index map from normalized string positions to original String.Index
// so we can compute bounding boxes for matches even after removing spaces.

let removableWhitespaceChars: CharacterSet = {
    var cs = CharacterSet.whitespacesAndNewlines
    cs.insert(charactersIn: "\u{3000}") // full-width space
    return cs
}()

func normalizeForMatch(_ s: String) -> (norm: String, indexMap: [String.Index]) {
    // indexMap[k] = original String.Index for norm character at position k
    var norm = ""
    var map: [String.Index] = []
    norm.reserveCapacity(s.count)
    map.reserveCapacity(s.count)

    var i = s.startIndex
    while i < s.endIndex {
        let ch = s[i]
        let scalar = ch.unicodeScalars.first
        let isRemovable: Bool = {
            if ch == "\u{3000}" { return true }
            if ch.isWhitespace { return true }
            if let sc = scalar { return removableWhitespaceChars.contains(sc) }
            return false
        }()
        if !isRemovable {
            norm.append(ch)
            map.append(i)
        }
        i = s.index(after: i)
    }
    return (norm, map)
}

func indexAt(_ string: String, from start: String.Index, offsetBy n: Int) -> String.Index {
    return string.index(start, offsetBy: n)
}

func unionBoxesForNormalizedRange(vnText: VNRecognizedText, normMap: [String.Index], normRange: Range<Int>) -> CGRect? {
    // Build union of per-character boxes for the original indices referenced by the normalized range.
    let s = vnText.string
    var rect = CGRect.null
    var gotAny = false

    for k in normRange.lowerBound..<normRange.upperBound {
        if k < 0 || k >= normMap.count { continue }
        let origIdx = normMap[k]
        let next = s.index(after: origIdx)
        if let r = try? vnText.boundingBox(for: origIdx..<next) {
            rect = rect.union(r.boundingBox)
            gotAny = true
        }
    }
    return gotAny ? rect : nil
}

func containsIgnoringSpaces(_ haystack: String, _ needle: String) -> Bool {
    let hn = normalizeForMatch(haystack).norm
    let nn = normalizeForMatch(needle).norm
    return !nn.isEmpty && hn.contains(nn)
}

// MARK: - Keyword hits

func findKeywordHits(pageIndex: Int, items: [ObsLine], keywords: [String]) -> [KeywordHit] {
    guard !keywords.isEmpty else { return [] }
    var hits: [KeywordHit] = []

    for kwRaw in keywords {
        let kw = normalizeForMatch(kwRaw).norm
        guard !kw.isEmpty else { continue }

        for it in items {
            let (sNorm, map) = normalizeForMatch(it.bestString)
            if sNorm.isEmpty { continue }

            var searchStart = 0
            while searchStart <= sNorm.count {
                let startIdx = indexAt(sNorm, from: sNorm.startIndex, offsetBy: searchStart)
                guard let range = sNorm.range(of: kw, range: startIdx..<sNorm.endIndex) else { break }

                let lower = sNorm.distance(from: sNorm.startIndex, to: range.lowerBound)
                let upper = sNorm.distance(from: sNorm.startIndex, to: range.upperBound)

                if let rect = unionBoxesForNormalizedRange(vnText: it.text, normMap: map, normRange: lower..<upper) {
                    // 実際にマッチした元テキスト範囲 (空白を含む原文) を復元する
                    var matched = kwRaw
                    if lower < map.count && upper - 1 < map.count {
                        let src = it.bestString
                        let oStart = map[lower]
                        let oEnd = src.index(after: map[upper - 1])
                        matched = String(src[oStart..<oEnd])
                    }
                    hits.append(KeywordHit(
                        keyword: kwRaw,
                        matchText: matched,
                        bbox: RectN(rect),
                        pageIndex: pageIndex
                    ))
                }

                searchStart = max(upper, searchStart + 1)
            }
        }
    }
    return hits
}

// MARK: - Key-Value extraction (layout)

// geometry
func yOverlapRatio(_ a: CGRect, _ b: CGRect) -> Double {
    let inter = max(0.0, Double(min(a.maxY, b.maxY) - max(a.minY, b.minY)))
    let uni = Double(max(a.maxY, b.maxY) - min(a.minY, b.minY))
    return uni == 0 ? 0 : inter / uni
}
func xGapRight(_ key: CGRect, _ cand: CGRect) -> Double { Double(cand.minX - key.maxX) }
func yGapBelow(_ key: CGRect, _ cand: CGRect) -> Double { Double(key.minY - cand.maxY) }

// A practical filter to avoid choosing other labels as values
func looksLikeLabel(_ s: String, labels: [String]) -> Bool {
    labels.contains(where: { containsIgnoringSpaces(s, $0) })
}

// 「氏名: 山田太郎」のようにラベルと値が同一OCR行にある場合、
// ラベル直後の文字列を値として取り出す (空白・全角空白を無視してラベルを探索)
func inlineValue(in text: String, label: String) -> String? {
    let (norm, map) = normalizeForMatch(text)
    let labelNorm = normalizeForMatch(label).norm
    guard !labelNorm.isEmpty, let r = norm.range(of: labelNorm) else { return nil }
    let upper = norm.distance(from: norm.startIndex, to: r.upperBound)
    guard upper >= 1, upper - 1 < map.count else { return nil }
    let afterIdx = text.index(after: map[upper - 1])
    var tail = String(text[afterIdx...])
    // 先頭の区切り文字と空白を除去
    let separators: Set<Character> = [":", "：", "|", "｜", "・", "=", "＝"]
    while let f = tail.first, f.isWhitespace || separators.contains(f) {
        tail.removeFirst()
    }
    let cleaned = tail.trimmingCharacters(in: .whitespacesAndNewlines)
    return cleaned.isEmpty ? nil : cleaned
}

// ラベルの種別から期待される値のパターンを検証し、スコアに加減点する。
// 「電話」ラベルの右に日付がある、といった誤選択を防ぐ。
func valuePatternBonus(label: String, value: String) -> Double {
    let v = value.precomposedStringWithCompatibilityMapping
    func matches(_ p: String) -> Bool { v.firstMatch(of: p) != nil }

    if label.contains("電話") || label.uppercased().contains("TEL") || label.uppercased().contains("FAX") {
        return matches(#"(?<!\d)0\d{1,4}-?\d{1,4}-?\d{3,4}(?!\d)"#) ? 0.8 : -0.3
    }
    if label.contains("メール") || label.lowercased().contains("mail") {
        return v.contains("@") ? 0.8 : -0.3
    }
    if label.contains("合計") || label.contains("金額") || label.contains("小計") || label.contains("請求") || label.contains("料金") {
        return matches(#"[¥￥]?\s?\d{1,3}(?:,\d{3})*(?:\.\d+)?\s?(?:円)?"#) && v.rangeOfCharacter(from: .decimalDigits) != nil ? 0.8 : -0.3
    }
    if label.contains("日付") || label.contains("年月日") || label.contains("日時") {
        return matches(#"\d{1,4}\s?[年\/\-\.]\s?\d{1,2}"#) || matches(#"令和|平成"#) ? 0.6 : -0.2
    }
    if label.contains("郵便") || label.contains("〒") {
        return matches(#"(?<!\d)\d{3}-?\d{4}(?!\d)"#) ? 0.8 : -0.3
    }
    return 0.0
}

// 連結時、ASCII英数字が両側にあるときのみスペースを挟む
// (日本語: "東京都"+"千代田区" → "東京都千代田区" / 英語: "John"+"Smith" → "John Smith")
func smartJoin(_ parts: [String]) -> String {
    func isAsciiAlnum(_ v: UInt32) -> Bool {
        (v >= 0x30 && v <= 0x39) || (v >= 0x41 && v <= 0x5A) || (v >= 0x61 && v <= 0x7A)
    }
    var out = ""
    for p in parts {
        if out.isEmpty { out = p; continue }
        if let prev = out.unicodeScalars.last, let next = p.unicodeScalars.first,
           isAsciiAlnum(prev.value) && isAsciiAlnum(next.value) {
            out += " " + p
        } else {
            out += p
        }
    }
    return out
}

func extractKeyValues(
    pageIndex: Int,
    lines: [OCRLine],
    labels: [String],
    mode: KVMode,
    maxXGap: Double,
    minYOverlap: Double,
    maxYGap: Double,
    multiline: Bool
) -> [KeyValuePair] {

    struct Item {
        let text: String
        let box: CGRect
    }

    // 「電話」と「電話番号」が両方ある場合に長い方を優先してマッチさせる
    let labelsByLength = labels.sorted { $0.count > $1.count }

    var items: [Item] = []
    items.reserveCapacity(lines.count * 2)

    for l in lines {
        // bboxを持たない行 (livetext補完行) はレイアウト探索の対象外。
        // ただし後述のインライン抽出 (linesを直接走査) では利用される。
        let box = l.bbox.cgRect
        if box.width <= 0 || box.height <= 0 { continue }
        if let words = l.words, !words.isEmpty {
            for w in words {
                items.append(Item(text: w.text, box: w.bbox.cgRect))
            }
        } else {
            items.append(Item(text: l.text, box: box))
        }
    }

    var pairs: [KeyValuePair] = []

    // 0) インライン形式: 「氏名: 山田太郎」のようにラベルと値が同一行にある場合。
    //    レイアウト探索より確実なので高スコアで登録する。
    for l in lines {
        for label in labelsByLength where containsIgnoringSpaces(l.text, label) {
            guard let v = inlineValue(in: l.text, label: label),
                  !looksLikeLabel(v, labels: labels) else { continue }
            let bonus = valuePatternBonus(label: label, value: v)
            pairs.append(KeyValuePair(
                key: label,
                value: v,
                keyBox: l.bbox,
                valueBox: l.bbox,
                pageIndex: pageIndex,
                method: "inline",
                score: 2.5 + bonus
            ))
            break // この行では最長マッチのラベル1つだけ採用
        }
    }

    // 1) レイアウト探索 (右 / 下)
    for keyItem in items {
        guard let label = labelsByLength.first(where: { containsIgnoringSpaces(keyItem.text, $0) }) else { continue }
        let keyBox = keyItem.box

        // アンカーitemから x方向にチェーン連結して値を組み立てる。
        // 「東京都 千代田区 丸の内 1-1-1」のように単語が分割された値を1つに結合する。
        func mergeChain(anchor: Item, rowItems: [Item]) -> (text: String, box: CGRect) {
            let sorted = rowItems.sorted { $0.box.minX < $1.box.minX }
            guard let anchorIdx = sorted.firstIndex(where: { $0.box == anchor.box && $0.text == anchor.text }) else {
                return (anchor.text, anchor.box)
            }
            var chain = [sorted[anchorIdx]]
            // 右方向: 隣接ギャップが maxXGap 以下の限り連結
            var j = anchorIdx + 1
            while j < sorted.count {
                let gap = Double(sorted[j].box.minX - chain.last!.box.maxX)
                if gap > maxXGap { break }
                chain.append(sorted[j])
                j += 1
            }
            // 左方向 (キーの右端より右にあるものだけ)
            var k = anchorIdx - 1
            while k >= 0 {
                let gap = Double(chain.first!.box.minX - sorted[k].box.maxX)
                if gap > maxXGap { break }
                if sorted[k].box.minX <= keyBox.maxX { break } // キー自身やキーより左は含めない
                chain.insert(sorted[k], at: 0)
                k -= 1
            }
            let text = smartJoin(chain.map(\.text))
            let box = unionRects(chain.map(\.box))
            return (text, box)
        }

        func bestRight() -> (text: String, box: CGRect, score: Double)? {
            // キー右側・同一yバンドの候補をすべて収集する
            var cands: [(Item, Double)] = []
            for cand in items {
                let gap = xGapRight(keyBox, cand.box)
                if gap <= 0 { continue }
                if gap > maxXGap { continue }

                let yo = yOverlapRatio(keyBox, cand.box)
                if yo < minYOverlap { continue }

                // Exclude other labels as values
                if looksLikeLabel(cand.text, labels: labels) { continue }

                let lengthBonus = min(0.15, Double(cand.text.count) * 0.01)
                let patternBonus = valuePatternBonus(label: label, value: cand.text)
                let score = (yo * 2.0) - gap + lengthBonus + patternBonus
                cands.append((cand, score))
            }
            guard let bestAnchor = cands.max(by: { $0.1 < $1.1 }) else { return nil }

            // アンカーと同じyバンドにある非ラベルitemをチェーン連結
            let rowItems = items.filter { cand in
                if looksLikeLabel(cand.text, labels: labels) { return false }
                if Double(cand.box.minX - keyBox.maxX) <= 0 { return false } // キーより右のみ
                return yOverlapRatio(bestAnchor.0.box, cand.box) >= minYOverlap
            }
            let merged = mergeChain(anchor: bestAnchor.0, rowItems: rowItems)
            return (merged.text, merged.box, bestAnchor.1)
        }

        func bestBelow() -> (text: String, box: CGRect, score: Double)? {
            var best: (Item, Double)? = nil
            for cand in items {
                let gap = yGapBelow(keyBox, cand.box)
                if gap <= 0 { continue }
                if gap > maxYGap { continue }

                if looksLikeLabel(cand.text, labels: labels) { continue }

                // Same-column preference: center x distance
                let keyCx = Double((keyBox.minX + keyBox.maxX) / 2)
                let candCx = Double((cand.box.minX + cand.box.maxX) / 2)
                let xdist = abs(candCx - keyCx)

                let lengthBonus = min(0.15, Double(cand.text.count) * 0.01)
                let patternBonus = valuePatternBonus(label: label, value: cand.text)
                let score = (1.0 - gap) - xdist + lengthBonus + patternBonus

                if best == nil || score > best!.1 {
                    best = (cand, score)
                }
            }
            guard let (anchor, score) = best else { return nil }

            // アンカーと同じ行 (yバンド) の非ラベルitemをチェーン連結
            let rowItems = items.filter { cand in
                if looksLikeLabel(cand.text, labels: labels) { return false }
                return yOverlapRatio(anchor.box, cand.box) >= minYOverlap
            }
            // belowモードではキー右端制約が意味を持たないため、キーboxをアンカー行の外に置いた仮想boxで代用
            let merged = mergeChainBelow(anchor: anchor, rowItems: rowItems, maxXGap: maxXGap)
            return (merged.text, merged.box, score)
        }

        // below用: 左右両方向にチェーン連結 (x制約なし)
        func mergeChainBelow(anchor: Item, rowItems: [Item], maxXGap: Double) -> (text: String, box: CGRect) {
            let sorted = rowItems.sorted { $0.box.minX < $1.box.minX }
            guard let anchorIdx = sorted.firstIndex(where: { $0.box == anchor.box && $0.text == anchor.text }) else {
                return (anchor.text, anchor.box)
            }
            var chain = [sorted[anchorIdx]]
            var j = anchorIdx + 1
            while j < sorted.count {
                let gap = Double(sorted[j].box.minX - chain.last!.box.maxX)
                if gap > maxXGap { break }
                chain.append(sorted[j])
                j += 1
            }
            var k = anchorIdx - 1
            while k >= 0 {
                let gap = Double(chain.first!.box.minX - sorted[k].box.maxX)
                if gap > maxXGap { break }
                chain.insert(sorted[k], at: 0)
                k -= 1
            }
            let text = smartJoin(chain.map(\.text))
            let box = unionRects(chain.map(\.box))
            return (text, box)
        }

        // 値の折返し行を連結する (住所の2行目など)。
        // 条件: 値行の直下 / 左端がそろっている / 行間が狭い / その行に別のラベルが無い。
        // 「別のラベルが無い」条件により、フォームの次項目の値を誤って連結することを防ぐ。
        func extendMultiline(_ initial: (text: String, box: CGRect)) -> (text: String, box: CGRect) {
            guard multiline else { return initial }
            var text = initial.text
            var box = initial.box
            var lastRowBox = initial.box

            for _ in 0..<3 { // 最大3行まで
                var anchor: Item? = nil
                var bestGap = Double.infinity
                for cand in items {
                    if looksLikeLabel(cand.text, labels: labels) { continue }
                    let gap = Double(lastRowBox.minY - cand.box.maxY)
                    if gap <= 0 { continue }
                    if gap > Double(lastRowBox.height) * 0.9 { continue }       // 狭い行間のみ
                    let leftDiff = abs(Double(cand.box.minX - box.minX))
                    if leftDiff > Double(lastRowBox.height) * 1.2 { continue }  // 左端そろえ
                    // その行に別のラベルが存在する場合はフォームの次項目とみなして連結しない
                    let rowHasLabel = items.contains { other in
                        looksLikeLabel(other.text, labels: labels) && yOverlapRatio(cand.box, other.box) >= minYOverlap
                    }
                    if rowHasLabel { continue }
                    if gap < bestGap { bestGap = gap; anchor = cand }
                }
                guard let a = anchor else { break }
                let rowItems = items.filter { cand in
                    if looksLikeLabel(cand.text, labels: labels) { return false }
                    return yOverlapRatio(a.box, cand.box) >= minYOverlap
                }
                let row = mergeChainBelow(anchor: a, rowItems: rowItems, maxXGap: maxXGap)
                text = smartJoin([text, row.text])
                box = box.union(row.box)
                lastRowBox = row.box
            }
            return (text, box)
        }

        let chosen: (text: String, box: CGRect, score: Double, method: String)?
        switch mode {
        case .right:
            if let r = bestRight() { let e = extendMultiline((r.text, r.box)); chosen = (e.text, e.box, r.score, "right") } else { chosen = nil }
        case .below:
            if let r = bestBelow() { let e = extendMultiline((r.text, r.box)); chosen = (e.text, e.box, r.score, "below") } else { chosen = nil }
        case .rightThenBelow:
            if let r = bestRight() { let e = extendMultiline((r.text, r.box)); chosen = (e.text, e.box, r.score, "right") }
            else if let r = bestBelow() { let e = extendMultiline((r.text, r.box)); chosen = (e.text, e.box, r.score, "below") }
            else { chosen = nil }
        }

        if let c = chosen {
            pairs.append(KeyValuePair(
                key: label,
                value: c.text,
                keyBox: RectN(keyBox),
                valueBox: RectN(c.box),
                pageIndex: pageIndex,
                method: c.method,
                score: c.score
            ))
        }
    }

    // Keep best per key
    var bestByKey: [String: KeyValuePair] = [:]
    for p in pairs {
        if let prev = bestByKey[p.key] {
            if p.score > prev.score { bestByKey[p.key] = p }
        } else {
            bestByKey[p.key] = p
        }
    }
    return Array(bestByKey.values).sorted { $0.key < $1.key }
}

// MARK: - Simple form parser (regex baseline)

// --parse-form 用の既定ラベル (レイアウトKV抽出に使用)
let defaultFormLabels = [
    "氏名", "お名前", "名前", "ご氏名",
    "住所", "所在地", "ご住所",
    "電話", "電話番号", "TEL", "Tel",
    "メール", "メールアドレス", "E-mail", "Email",
    "日付", "年月日", "日時",
    "合計", "小計", "金額", "御請求額", "ご請求金額", "請求金額"
]

func parseForm(from rawText: String, keyValues: [KeyValuePair]) -> FormParseResult {
    var r = FormParseResult()
    var sources: [String: String] = [:]

    // OCRは全角数字 (０-９)・全角英字を返すことがあるため、
    // NFKC互換分解で半角に正規化してから正規表現をかける
    let text = rawText.precomposedStringWithCompatibilityMapping

    // 1) レイアウトベースのKV抽出結果を最優先で採用 (スコア最大のものを選択)
    func fromKV(_ keys: [String]) -> String? {
        keyValues
            .filter { p in keys.contains(where: { p.key.localizedCaseInsensitiveContains($0) }) }
            .max(by: { $0.score < $1.score })?
            .value
    }

    // 軽量バリデーション: KVが形式的に不正な値を拾った場合は破棄して正規表現に委ねる
    func digitsCount(_ s: String) -> Int {
        s.precomposedStringWithCompatibilityMapping.unicodeScalars.filter { $0.value >= 0x30 && $0.value <= 0x39 }.count
    }

    if let v = fromKV(["氏名", "お名前", "名前"]) { r.name = v; sources["name"] = "layout-kv" }
    if let v = fromKV(["住所", "所在地"]), v.count >= 3 { r.address = v; sources["address"] = "layout-kv" }
    if let v = fromKV(["電話", "TEL"]), digitsCount(v) >= 6 { r.phone = v; sources["phone"] = "layout-kv" }
    if let v = fromKV(["メール", "mail"]), v.contains("@") { r.email = v; sources["email"] = "layout-kv" }
    if let v = fromKV(["日付", "年月日", "日時"]), digitsCount(v) >= 2 { r.date = v; sources["date"] = "layout-kv" }
    if let v = fromKV(["合計", "金額", "小計", "請求"]), digitsCount(v) >= 1 { r.amount = v; sources["amount"] = "layout-kv" }

    // 2) 埋まらなかったフィールドは正規表現でフォールバック
    if r.phone == nil {
        let phonePatterns = [
            #"(?<!\d)(0\d{1,4}-\d{1,4}-\d{3,4})(?!\d)"#,
            #"(?<![\d-])(0\d{9,10})(?![\d-])"#
        ]
        for p in phonePatterns {
            if let m = text.firstMatch(of: p) { r.phone = m; sources["phone"] = "regex"; break }
        }
    }

    if r.email == nil, let m = text.firstMatch(of: #"[A-Z0-9a-z._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#) {
        r.email = m
        sources["email"] = "regex"
    }

    if r.date == nil {
        let datePatterns = [
            #"令和\s?(?:\d{1,2}|元)\s?年\s?\d{1,2}\s?月\s?\d{1,2}\s?日"#,
            #"(?:19|20)\d{2}\s?年\s?\d{1,2}\s?月\s?\d{1,2}\s?日"#,
            #"(?:19|20)\d{2}[\/\-\.]\d{1,2}[\/\-\.]\d{1,2}"#
        ]
        for p in datePatterns {
            if let m = text.firstMatch(of: p) { r.date = m; sources["date"] = "regex"; break }
        }
    }

    if r.amount == nil, let m = text.firstMatch(of: #"¥\s?\d{1,3}(?:,\d{3})*(?:\.\d{1,2})?|\d{1,3}(?:,\d{3})+\s?円|\d+\s?円"#) {
        r.amount = m
        sources["amount"] = "regex"
    }

    // ラベル行探索は元テキストに対して行う (氏名等は全角のまま比較)
    if r.name == nil, let m = rawText.lineValue(afterAnyOf: ["氏名", "お名前", "名前"]) {
        r.name = m
        sources["name"] = "label-line"
    }
    if r.address == nil, let m = rawText.lineValue(afterAnyOf: ["住所", "所在地"]) {
        r.address = m
        sources["address"] = "label-line"
    }

    for (k, v) in sources { r.rawHints[k + "_source"] = v }
    return r
}


// MARK: - Presets & Row grouping helpers

func parsePresetList(_ s: String) -> [String] {
    let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty { return [] }
    return trimmed.split(whereSeparator: { $0 == "," || $0 == " " || $0 == ";" })
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        .filter { !$0.isEmpty }
}

// Groups OCR lines into row-like clusters (same y band), then concatenates text left-to-right.
func buildRowBlocks(from lines: [OCRLine], yDeltaFactor: Double, xGapFactor: Double) -> [OCRRowBlock] {
    if lines.isEmpty { return [] }
    let rects: [CGRect] = lines.map { $0.bbox.cgRect }

    // sort by y then x
    let idxs = Array(lines.indices).sorted { i, j in
        let a = rects[i]
        let b = rects[j]
        if abs(a.midY - b.midY) > 1.0 { return a.midY < b.midY }
        return a.minX < b.minX
    }

    let heights = idxs.map { Double(rects[$0].height) }.sorted()
    let medianH = heights[heights.count / 2]
    let yTol = max(1.0, medianH * yDeltaFactor)
    let xGapMax = max(1.0, medianH * xGapFactor)

    var rows: [[Int]] = []
    var current: [Int] = []
    var currentMidY: Double = 0.0

    func startRow(with i: Int) {
        current = [i]
        currentMidY = Double(rects[i].midY)
    }
    func flush() {
        if !current.isEmpty { rows.append(current) }
        current.removeAll(keepingCapacity: true)
    }

    startRow(with: idxs[0])

    for k in 1..<idxs.count {
        let i = idxs[k]
        let r = rects[i]
        let lastIdx = current.last!
        let lastRect = rects[lastIdx]

        let sameBand = abs(Double(r.midY) - currentMidY) <= yTol
        let xGap = Double(r.minX - lastRect.maxX)
        let okX = (xGap >= 0 ? xGap <= xGapMax : true) // negative means overlap; allow

        if sameBand && okX {
            current.append(i)
            // update running midY
            let n = Double(current.count)
            currentMidY = (currentMidY * (n - 1.0) + Double(r.midY)) / n
        } else {
            flush()
            startRow(with: i)
        }
    }
    flush()

    var out: [OCRRowBlock] = []
    out.reserveCapacity(rows.count)

    for (ri, idxList) in rows.enumerated() {
        let sortedIdx = idxList.sorted { rects[$0].minX < rects[$1].minX }
        let bbox = RectN(unionRects(sortedIdx.map { lines[$0].bbox.cgRect }))
        // keep source line breaks (important when Vision splits line pieces)
        let text = sortedIdx.map { lines[$0].text }.joined(separator: "\n")
        out.append(OCRRowBlock(index: ri, bbox: bbox, text: text, lineIndexes: sortedIdx))
    }
    return out
}


func buildRowBlocksLines(from lines: [OCRLine]) -> [OCRRowBlock] {
    // One row block per OCR line (source-newline faithful)
    return lines.enumerated().map { (i, line) in
        OCRRowBlock(index: i, bbox: line.bbox, text: line.text, lineIndexes: [i])
    }
}




