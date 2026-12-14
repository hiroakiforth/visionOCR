import Foundation
import CoreGraphics
import Vision

// 4D プラグイン (C++) から呼ばれる Swift 側の入口。
// Core/ 以下は CLI (OCRFormCLI) の処理本体をそのままコピーしたもの。
// CLI の各 *Command.swift (ArgumentParser) の代わりに、4D の Object から受け取った
// オプション辞書を CLI と同じ既定値・同じ検証で各 Options 構造体に詰め替える。
//
// 出力は CLI の writeData(…, to: path) をそのまま使い、一時ファイルに書かせてから読み戻す
// (Core のコードを一切書き換えずに済ませるため)。

// MARK: - C 入口

/// cmd: 1=ocr 2=faces 3=objects 4=barcode 5=symbologies
/// path / options は UTF-16 (4D の文字列そのまま)。options は JSON テキスト (空なら既定値)。
/// 戻り値は malloc した NUL 終端 UTF-16 の JSON。呼び出し側が vocr_free で解放する。
@_cdecl("vocr_run")
public func vocr_run(_ cmd: Int32,
                     _ pathPtr: UnsafePointer<UInt16>?, _ pathLen: Int32,
                     _ optsPtr: UnsafePointer<UInt16>?, _ optsLen: Int32) -> UnsafeMutablePointer<UInt16>? {
    let path = utf16String(pathPtr, pathLen)
    let optsJSON = utf16String(optsPtr, optsLen)

    let json: String
    do {
        let opts = try parseOptions(optsJSON)
        let result: Any
        switch cmd {
        case 1: result = try runOCRForPlugin(path: path, o: opts)
        case 2: result = try runFacesForPlugin(path: path, o: opts)
        case 3: result = try runObjectsForPlugin(path: path, o: opts)
        case 4: result = try runBarcodeForPlugin(path: path, o: opts)
        case 5: result = supportedSymbologies().map { shortSymbologyName($0) }
        default: throw pluginError(90, "Unknown command selector \(cmd)")
        }
        json = try toJSONString(result)
    } catch {
        let e: [String: Any] = ["success": false, "error": error.localizedDescription, "errorCode": (error as NSError).code]
        json = (try? toJSONString(e)) ?? #"{"success":false,"error":"internal"}"#
    }
    return makeUTF16Buffer(json)
}

@_cdecl("vocr_free")
public func vocr_free(_ p: UnsafeMutablePointer<UInt16>?) {
    free(p)
}

// MARK: - コマンド

private func runOCRForPlugin(path: String, o: Opts) throws -> Any {
    let input = try resolveInputPath(path)
    let inputIsPDF = isPDF(input)

    var opts = CLIOptions(inputPath: input)
    opts.lang = o.string("lang") ?? opts.lang
    if let f = o.string("format") {
        guard let v = OutputFormat(rawValue: f.lowercased()) else { throw optErr("format", "json|scsv") }
        opts.format = v
    }
    opts.minConfidence = o.float("min-confidence") ?? opts.minConfidence
    opts.useAltCandidates = try o.bool("alt-candidates") ?? opts.useAltCandidates
    opts.altCandidatesCount = o.int("alt-count") ?? opts.altCandidatesCount
    opts.altConfidenceThreshold = o.float("alt-threshold") ?? opts.altConfidenceThreshold
    opts.parseForm = try o.bool("parse-form") ?? false
    opts.pdfDPI = CGFloat(o.double("pdf-dpi") ?? 220)
    if let g = o.string("granularity") {
        guard let v = Granularity(rawValue: g.lowercased()) else { throw optErr("granularity", "simple|full") }
        opts.granularity = v
    }
    opts.keywords = o.list("keywords") ?? []
    // CLI と同じく deskew / preprocess 未指定時は 画像 on / PDF off
    opts.deskew = try o.bool("deskew") ?? !inputIsPDF
    opts.kvLabels = o.list("kv-labels") ?? []
    if let m = o.string("kv-mode") {
        guard let v = KVMode(rawValue: m.lowercased()) else { throw optErr("kv-mode", "right|right-then-below|below") }
        opts.kvMode = v
    }
    opts.kvMaxXGap = o.double("kv-max-xgap") ?? opts.kvMaxXGap
    opts.kvMinYOverlap = o.double("kv-yoverlap") ?? opts.kvMinYOverlap
    opts.kvMaxYGap = o.double("kv-max-ygap") ?? opts.kvMaxYGap
    opts.preprocess = try o.bool("preprocess") ?? !inputIsPDF
    opts.preMode = (o.string("pre-mode") ?? opts.preMode).lowercased()
    guard ["manual", "enhance"].contains(opts.preMode) else { throw optErr("pre-mode", "manual|enhance") }
    opts.preContrast = o.double("pre-contrast") ?? opts.preContrast
    opts.preSharpness = o.double("pre-sharpness") ?? opts.preSharpness
    opts.preGamma = o.double("pre-gamma") ?? opts.preGamma
    opts.preUnsharpRadius = o.double("pre-unsharp-radius") ?? opts.preUnsharpRadius
    opts.preUnsharpIntensity = o.double("pre-unsharp-intensity") ?? opts.preUnsharpIntensity
    opts.twoPass = try o.bool("two-pass") ?? opts.twoPass
    opts.pass1MinTextHeight = o.double("pass1-min-text-height") ?? opts.pass1MinTextHeight
    opts.pass2MinTextHeight = o.double("pass2-min-text-height") ?? opts.pass2MinTextHeight
    opts.mergeIoU = o.double("merge-iou") ?? opts.mergeIoU
    opts.ocrRevision = o.string("ocr-revision") ?? opts.ocrRevision
    opts.langCorrection = try o.bool("lang-correction") ?? opts.langCorrection
    opts.blockPresets = o.list("block-presets")?.joined(separator: ",") ?? ""
    opts.rowYDeltaFactor = o.double("row-y-factor") ?? opts.rowYDeltaFactor
    opts.rowXGapFactor = o.double("row-xgap-factor") ?? opts.rowXGapFactor
    opts.rowMode = o.string("row-mode") ?? opts.rowMode
    opts.columnsOverlapMin = o.double("columns-overlap-min") ?? opts.columnsOverlapMin
    opts.columnsGapMax = o.double("columns-gap-max") ?? opts.columnsGapMax
    opts.columnsParaGap = o.double("columns-para-gap") ?? opts.columnsParaGap
    opts.blockAlgo = (o.string("block-algo") ?? opts.blockAlgo).lowercased()
    guard ["adaptive", "legacy"].contains(opts.blockAlgo) else { throw optErr("block-algo", "adaptive|legacy") }
    opts.blockVGapFactor = o.double("block-vgap") ?? opts.blockVGapFactor
    opts.alignTolFactor = o.double("align-tol") ?? opts.alignTolFactor
    opts.paraGapFactor = o.double("para-gap-factor") ?? opts.paraGapFactor
    opts.kvMultiline = try o.bool("kv-multiline") ?? opts.kvMultiline
    opts.engine = (o.string("engine") ?? opts.engine).lowercased()
    guard ["vision", "livetext", "both"].contains(opts.engine) else { throw optErr("engine", "vision|livetext|both") }

    var warnings: [String] = []
    // Live Text (VisionKit) は内部でメインスレッドに処理を回すため、メインスレッド
    // (= 4D のコオペラティブプロセス) をブロックするとデッドロックする (OCREngine.swift の注意書き参照)。
    // メインスレッドから呼ばれた場合は vision のみに落とす。
    if opts.engine != "vision" && Thread.isMainThread {
        warnings.append("engine '\(opts.engine)' needs a preemptive process (worker); fell back to 'vision'")
        opts.engine = "vision"
    }

    let tmp = tempPath(ext: opts.format == .json ? "json" : "csv")
    defer { try? FileManager.default.removeItem(atPath: tmp) }
    opts.outPath = tmp

    let runOpts = opts
    // パイプラインの警告 (Live Text の失敗・スキップなど) を結果の warnings に入れる
    let wlock = NSLock()
    var pipelineWarnings: [String] = []
    warningSink = { msg in wlock.lock(); pipelineWarnings.append(msg); wlock.unlock() }
    defer { warningSink = nil }
    try runAsyncBlocking { try await runOCRPipeline(opts: runOpts) }
    wlock.lock(); warnings.append(contentsOf: pipelineWarnings); wlock.unlock()

    let data = try Data(contentsOf: URL(fileURLWithPath: tmp))
    if opts.format == .scsv {
        var r: [String: Any] = ["success": true, "command": "ocr", "format": "scsv",
                                "text": String(decoding: data, as: UTF8.self)]
        if !warnings.isEmpty { r["warnings"] = warnings }
        return r
    }
    return try wrapResult(data, warnings: warnings)
}

private func runFacesForPlugin(path: String, o: Opts) throws -> Any {
    var f = FacesOptions()
    f.inputPath = try resolveInputPath(path)
    f.landmarks = try o.bool("landmarks") ?? true
    f.quality = try o.bool("quality") ?? true
    f.cropDir = try o.string("crop-dir").map { try resolvePath($0) }
    f.cropPadding = max(0, o.double("crop-padding") ?? 0.20)
    let fmt = (o.string("crop-format") ?? "jpg").lowercased()
    guard ["jpg", "jpeg", "png"].contains(fmt) else { throw optErr("crop-format", "jpg|png") }
    f.cropFormat = fmt == "png" ? "png" : "jpg"
    f.pdfDPI = CGFloat(o.double("pdf-dpi") ?? 220)
    f.minConfidence = o.double("min-confidence") ?? 0.0

    // FacesCommand.run() と同じ処理 (出力先だけ戻り値に変更)
    let images: [CGImage] = isPDF(f.inputPath)
        ? try loadPageImages(path: f.inputPath, pdfDPI: f.pdfDPI)
        : [try readImageUpright(path: f.inputPath)]
    let baseName = ((f.inputPath as NSString).lastPathComponent as NSString).deletingPathExtension
    var pages: [FacePageOut] = []
    for (i, img) in images.enumerated() {
        pages.append(try detectFaces(in: img, pageIndex: i, opts: f, baseName: baseName))
    }
    let bundle = FacesBundle(command: "faces", input: f.inputPath,
                             landmarks: f.landmarks, quality: f.quality,
                             cropDir: f.cropDir, cropPadding: f.cropPadding,
                             pages: pages)
    return try wrapResult(try JSONEncoder().encode(bundle), warnings: [])
}

private func runObjectsForPlugin(path: String, o: Opts) throws -> Any {
    var v = VisionSubOptions()
    v.inputPath = try resolveInputPath(path)
    v.pdfDPI = CGFloat(o.double("pdf-dpi") ?? 220)
    v.top = o.int("top") ?? 10
    guard v.top > 0 else { throw optErr("top", "正の整数") }
    v.minConfidence = o.double("min-confidence") ?? 0.1
    if let s = o.string("saliency") {
        guard let m = SaliencyMode(rawValue: s.lowercased()) else { throw optErr("saliency", "off|attention|objectness|both") }
        v.saliency = m
    }
    v.modelPath = try o.string("model").map { try resolvePath($0) }
    v.modelMinConfidence = o.double("model-min-confidence") ?? 0.0
    switch (o.string("model-crop") ?? "fill").lowercased() {
    case "fill": v.modelCrop = .scaleFill
    case "fit": v.modelCrop = .scaleFit
    case "center": v.modelCrop = .centerCrop
    default: throw optErr("model-crop", "fill|fit|center")
    }
    let tmp = tempPath(ext: "json")
    defer { try? FileManager.default.removeItem(atPath: tmp) }
    v.outPath = tmp
    try runObjects(v)
    return try wrapResult(try Data(contentsOf: URL(fileURLWithPath: tmp)), warnings: [])
}

private func runBarcodeForPlugin(path: String, o: Opts) throws -> Any {
    var v = VisionSubOptions()
    v.inputPath = try resolveInputPath(path)
    v.pdfDPI = CGFloat(o.double("pdf-dpi") ?? 220)
    v.symbologies = (o.list("symbologies") ?? []).map { $0.lowercased() }
    let tmp = tempPath(ext: "json")
    defer { try? FileManager.default.removeItem(atPath: tmp) }
    v.outPath = tmp
    try runBarcode(v)
    return try wrapResult(try Data(contentsOf: URL(fileURLWithPath: tmp)), warnings: [])
}

// MARK: - オプション辞書

/// 4D の Object を JSON 経由で受け取った辞書。
/// キーは CLI の長いオプション名 ("min-confidence") でも camelCase ("minConfidence") でもよい
/// (ハイフン・アンダースコアを除き、大文字小文字を無視して照合)。
struct Opts {
    private var dict: [String: Any] = [:]

    init(_ raw: [String: Any]) {
        for (k, v) in raw where !(v is NSNull) { dict[Opts.norm(k)] = v }
    }

    static func norm(_ k: String) -> String {
        k.lowercased().filter { $0 != "-" && $0 != "_" }
    }

    func value(_ cliName: String) -> Any? { dict[Opts.norm(cliName)] }

    func string(_ k: String) -> String? {
        switch value(k) {
        case let s as String: return s
        case let n as NSNumber: return n.stringValue
        default: return nil
        }
    }
    func double(_ k: String) -> Double? {
        switch value(k) {
        case let n as NSNumber: return n.doubleValue
        case let s as String: return Double(s)
        default: return nil
        }
    }
    func float(_ k: String) -> Float? { double(k).map { Float($0) } }
    func int(_ k: String) -> Int? { double(k).map { Int($0) } }

    /// true/false のほか CLI と同じ on|off|yes|no|1|0 も受け付ける
    func bool(_ k: String) throws -> Bool? {
        guard let v = value(k) else { return nil }
        if let n = v as? NSNumber { return n.boolValue }
        if let s = v as? String {
            switch s.lowercased() {
            case "on", "true", "1", "yes": return true
            case "off", "false", "0", "no": return false
            default: break
            }
        }
        throw optErr(k, "true|false (on|off)")
    }

    /// コレクション、またはカンマ区切りテキスト
    func list(_ k: String) -> [String]? {
        switch value(k) {
        case let a as [Any]:
            return a.map { "\($0)".trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        case let s as String:
            return s.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        default: return nil
        }
    }
}

private func parseOptions(_ json: String) throws -> Opts {
    let t = json.trimmingCharacters(in: .whitespacesAndNewlines)
    if t.isEmpty || t == "null" { return Opts([:]) }
    guard let obj = try JSONSerialization.jsonObject(with: Data(t.utf8)) as? [String: Any] else {
        throw pluginError(91, "options must be an object")
    }
    return Opts(obj)
}

// MARK: - パス

/// 4D からは POSIX パス ("/Users/…") と、macOS の 4D が返す HFS 形式
/// ("Macintosh HD:Users:…", File.platformPath や Get 4D folder の値) の両方が来る。
func resolvePath(_ p: String) throws -> String {
    let s = p.trimmingCharacters(in: .whitespacesAndNewlines)
    if s.isEmpty { throw pluginError(92, "path is empty") }
    if s.hasPrefix("/") { return s }
    if s.hasPrefix("~") { return (s as NSString).expandingTildeInPath }
    if s.contains(":") {
        // kCFURLHFSPathStyle は Swift から使用不可 (unavailable) のため自前で変換する。
        // "Vol:a:b" → 起動ボリュームなら "/a/b"、それ以外は "/Volumes/Vol/a/b"。
        // HFS の要素名中の "/" は POSIX では ":" になる。
        return hfsToPOSIX(s)
    }
    return s
}

func hfsToPOSIX(_ s: String) -> String {
    var comps = s.components(separatedBy: ":")
    if comps.last == "" { comps.removeLast() }
    guard let vol = comps.first, !vol.isEmpty else { return s }
    let rest = comps.dropFirst().map { $0.replacingOccurrences(of: "/", with: ":") }
    let bootName = (try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeNameKey]).volumeName) ?? nil
    let base = (vol == bootName) ? "" : "/Volumes/" + vol.replacingOccurrences(of: "/", with: ":")
    let path = base + "/" + rest.joined(separator: "/")
    return path.isEmpty ? "/" : path
}

private func resolveInputPath(_ p: String) throws -> String {
    let r = try resolvePath(p)
    guard FileManager.default.fileExists(atPath: r) else { throw pluginError(93, "File not found: \(r)") }
    return r
}

// MARK: - 補助

private func pluginError(_ code: Int, _ msg: String) -> NSError {
    NSError(domain: "visionOCR", code: code, userInfo: [NSLocalizedDescriptionKey: msg])
}

private func optErr(_ k: String, _ allowed: String) -> NSError {
    pluginError(94, "option '\(k)' must be \(allowed)")
}

private func tempPath(ext: String) -> String {
    (NSTemporaryDirectory() as NSString).appendingPathComponent("visionOCR-\(UUID().uuidString).\(ext)")
}

/// CLI の JSON をそのまま中身にして success / warnings を付け足す
private func wrapResult(_ data: Data, warnings: [String]) throws -> Any {
    guard var obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
        throw pluginError(95, "unexpected output")
    }
    obj["success"] = true
    if !warnings.isEmpty { obj["warnings"] = warnings }
    return obj
}

private func toJSONString(_ v: Any) throws -> String {
    let d = try JSONSerialization.data(withJSONObject: v, options: [.sortedKeys])
    return String(decoding: d, as: UTF8.self)
}

private func utf16String(_ p: UnsafePointer<UInt16>?, _ n: Int32) -> String {
    guard let p = p, n > 0 else { return "" }
    return String(utf16CodeUnits: p, count: Int(n))
}

private func makeUTF16Buffer(_ s: String) -> UnsafeMutablePointer<UInt16>? {
    let units = Array(s.utf16)
    guard let buf = malloc((units.count + 1) * MemoryLayout<UInt16>.size)?.assumingMemoryBound(to: UInt16.self) else { return nil }
    units.withUnsafeBufferPointer { buf.update(from: $0.baseAddress!, count: units.count) }
    buf[units.count] = 0
    return buf
}

/// 4D のコマンド呼び出しは同期なので、async の OCR パイプラインを待ち合わせる。
/// Task.detached は協調スレッドプール上で動くので、呼び出しスレッドを待たせても進む。
private final class ResultBox: @unchecked Sendable { var error: Error? }

private func runAsyncBlocking(_ body: @escaping @Sendable () async throws -> Void) throws {
    let sem = DispatchSemaphore(value: 0)
    let box = ResultBox()
    Task.detached {
        do { try await body() } catch { box.error = error }
        sem.signal()
    }
    // 待っている間も 4D に制御を返す (PA_YieldAbsolute)。
    // 協調プロセスで呼ばれたときに 4D 全体 (メインプロセスの画面更新など) が止まらないようにする。
    while sem.wait(timeout: .now() + .milliseconds(30)) == .timedOut {
        hostYield?()
    }
    if let e = box.error { throw e }
}

/// C++ 側から PA_YieldAbsolute を渡してもらう (プラグイン読み込み時に 1 回)
nonisolated(unsafe) private var hostYield: (@convention(c) () -> Void)? = nil
@_cdecl("vocr_set_yield")
public func vocr_set_yield(_ f: (@convention(c) () -> Void)?) {
    hostYield = f
}
