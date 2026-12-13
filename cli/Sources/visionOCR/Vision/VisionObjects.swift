import Foundation
import Vision
import CoreML
import CoreGraphics
import ImageIO

// ============================================================
// VisionObjects.swift  (draft v0.1)
//
// Adds two subcommands to `visionOCR`:
//   visionOCR objects  --input <image|pdf> [options]   画像分類 + 注目領域(saliency) + 任意の Core ML モデル
//   visionOCR barcode  --input <image|pdf> [options]   バーコード / QR 検出
//
// Reuses from main.swift (same module): RectN, PointN, isPDF, renderPDFPages, writeData, JSONEncoder.pretty
//
// Coordinates: bbox は既存の OCR 出力と同じく正規化 (0..1)・左下原点 (Vision 座標系)。
//
// [GUESS] マーク = 実機 (macOS) で未検証の箇所。この draft は Linux 上で書いたので
//          コンパイルも未確認。
// ============================================================


// MARK: - Output models

struct LabelScore: Codable {
    let identifier: String
    let confidence: Double
}

struct SalientRegion: Codable {
    let bbox: RectN
    let confidence: Double
}

struct SaliencyResult: Codable {
    let attention: [SalientRegion]?   // VNGenerateAttentionBasedSaliencyImageRequest (人の視線が向きやすい領域)
    let objectness: [SalientRegion]?  // VNGenerateObjectnessBasedSaliencyImageRequest (物体らしい領域)
}

struct DetectedObject: Codable {
    let bbox: RectN
    let confidence: Double
    let labels: [LabelScore]
}

struct FeatureSummary: Codable {
    let name: String
    let type: String
    let shape: [Int]?
    let values: [Double]?   // 要素数が少ない場合のみ出力 (<= 64)
}

struct CustomModelResult: Codable {
    let model: String
    let classifications: [LabelScore]?
    let objects: [DetectedObject]?
    let features: [FeatureSummary]?
}

struct ObjectsPage: Codable {
    let page: Int
    let width: Int
    let height: Int
    let classifications: [LabelScore]
    let saliency: SaliencyResult?
    let customModel: CustomModelResult?
}

struct BarcodeHit: Codable {
    let symbology: String
    let payload: String?
    let payloadBase64: String?   // 文字列化できないバイナリ payload 用 (macOS 14+)
    let confidence: Double
    let bbox: RectN
    let topLeft: PointN
    let topRight: PointN
    let bottomRight: PointN
    let bottomLeft: PointN
}

struct BarcodePage: Codable {
    let page: Int
    let width: Int
    let height: Int
    let barcodes: [BarcodeHit]
}

struct VisionCommandOutput<P: Codable>: Codable {
    let command: String
    let input: String
    let pages: [P]
}

// MARK: - Options

enum SaliencyMode: String { case off, attention, objectness, both }

struct VisionSubOptions {
    var inputPath: String = ""
    var outPath: String? = nil
    var pdfDPI: CGFloat = 220

    // objects
    var top: Int = 10
    var minConfidence: Double = 0.1
    var saliency: SaliencyMode = .both
    var modelPath: String? = nil
    var modelMinConfidence: Double = 0.0
    var modelCrop: VNImageCropAndScaleOption = .scaleFill

    // barcode
    var symbologies: [String] = []   // empty = all supported
}
// (argv parsing removed: options now come from ObjectsCommand / BarcodeCommand)

// MARK: - Image loading (with EXIF orientation)

struct LoadedPage {
    let image: CGImage
    let orientation: CGImagePropertyOrientation
}

/// 写真 (iPhone 等) は EXIF の向き情報を持つので、Vision に orientation を渡す。
/// 既存の readImage() は OCR 用で向きを見ていないため、ここでは別に読む。
func loadPagesForVision(path: String, pdfDPI: CGFloat) throws -> [LoadedPage] {
    if isPDF(path) {
        return try renderPDFPages(path: path, dpi: pdfDPI).map { LoadedPage(image: $0, orientation: .up) }
    }
    let url = URL(fileURLWithPath: path) as CFURL
    guard let src = CGImageSourceCreateWithURL(url, nil),
          let cg = CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else {
        throw NSError(domain: "visionOCR", code: 1, userInfo: [NSLocalizedDescriptionKey: "Cannot load image: \(path)"])
    }
    var orientation = CGImagePropertyOrientation.up
    if let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
       let raw = props[kCGImagePropertyOrientation] as? UInt32,
       let o = CGImagePropertyOrientation(rawValue: raw) {
        orientation = o
    }
    return [LoadedPage(image: cg, orientation: orientation)]
}

func round4(_ v: Double) -> Double { (v * 10000).rounded() / 10000 }

// MARK: - objects

func salientRegions(_ obs: VNSaliencyImageObservation?) -> [SalientRegion] {
    guard let objs = obs?.salientObjects else { return [] }
    return objs.map { SalientRegion(bbox: RectN($0.boundingBox), confidence: round4(Double($0.confidence))) }
}

/// .mlmodel / .mlpackage はコンパイルしてから読む。.mlmodelc はそのまま。
func loadCoreMLModel(path: String) throws -> VNCoreMLModel {
    var url = URL(fileURLWithPath: path)
    if url.pathExtension.lowercased() != "mlmodelc" {
        // [GUESS] 同期版 compileModel(at:) は新しい SDK で deprecated 警告が出るかもしれないが、macOS 13 では動くはず
        url = try MLModel.compileModel(at: url)
    }
    let config = MLModelConfiguration()
    config.computeUnits = .all
    let ml = try MLModel(contentsOf: url, configuration: config)
    return try VNCoreMLModel(for: ml)
}

func featureTypeName(_ t: MLFeatureType) -> String {
    switch t {
    case .multiArray: return "multiArray"
    case .image: return "image"
    case .string: return "string"
    case .double: return "double"
    case .int64: return "int64"
    case .dictionary: return "dictionary"
    case .sequence: return "sequence"
    default: return "other"
    }
}

func summarizeCustomResults(model: String, results: [VNObservation], minConfidence: Double, top: Int) -> CustomModelResult {
    var classes: [LabelScore] = []
    var objects: [DetectedObject] = []
    var features: [FeatureSummary] = []

    for r in results {
        if let o = r as? VNRecognizedObjectObservation {          // 物体検出モデル (YOLO 系など)
            guard Double(o.confidence) >= minConfidence else { continue }
            let labels = o.labels.prefix(5).map { LabelScore(identifier: $0.identifier, confidence: round4(Double($0.confidence))) }
            objects.append(DetectedObject(bbox: RectN(o.boundingBox), confidence: round4(Double(o.confidence)), labels: Array(labels)))
        } else if let c = r as? VNClassificationObservation {     // 分類モデル
            guard Double(c.confidence) >= minConfidence else { continue }
            classes.append(LabelScore(identifier: c.identifier, confidence: round4(Double(c.confidence))))
        } else if let f = r as? VNCoreMLFeatureValueObservation { // それ以外 (生の出力テンソルなど)
            let fv = f.featureValue
            var shape: [Int]? = nil
            var values: [Double]? = nil
            if let arr = fv.multiArrayValue {
                shape = arr.shape.map { $0.intValue }
                if arr.count <= 64 {
                    values = (0..<arr.count).map { round4(arr[$0].doubleValue) }
                }
            }
            // [GUESS] featureName は macOS 10.15+ で利用可能のはず
            features.append(FeatureSummary(name: f.featureName, type: featureTypeName(fv.type), shape: shape, values: values))
        } else if r is VNPixelBufferObservation {                 // 画像出力モデル (セグメンテーション等) は中身を出さない
            features.append(FeatureSummary(name: "pixelBuffer", type: "image", shape: nil, values: nil))
        }
    }
    classes.sort { $0.confidence > $1.confidence }
    return CustomModelResult(
        model: model,
        classifications: classes.isEmpty ? nil : Array(classes.prefix(top)),
        objects: objects.isEmpty ? nil : objects,
        features: features.isEmpty ? nil : features
    )
}

func runObjects(_ o: VisionSubOptions) throws {
    let pages = try loadPagesForVision(path: o.inputPath, pdfDPI: o.pdfDPI)
    let coreML: VNCoreMLModel? = try o.modelPath.map { try loadCoreMLModel(path: $0) }

    var out: [ObjectsPage] = []
    for (idx, p) in pages.enumerated() {
        let handler = VNImageRequestHandler(cgImage: p.image, orientation: p.orientation, options: [:])

        let classify = VNClassifyImageRequest()
        var requests: [VNRequest] = [classify]

        let attention = (o.saliency == .attention || o.saliency == .both) ? VNGenerateAttentionBasedSaliencyImageRequest() : nil
        let objectness = (o.saliency == .objectness || o.saliency == .both) ? VNGenerateObjectnessBasedSaliencyImageRequest() : nil
        if let r = attention { requests.append(r) }
        if let r = objectness { requests.append(r) }

        var custom: VNCoreMLRequest? = nil
        if let m = coreML {
            let r = VNCoreMLRequest(model: m)
            r.imageCropAndScaleOption = o.modelCrop
            custom = r
            requests.append(r)
        }

        try handler.perform(requests)

        // VNClassifyImageRequest は約 1,300 ラベル全部にスコアを返すので、しきい値と上位 N 件で絞る
        let labels = (classify.results ?? [])
            .filter { Double($0.confidence) >= o.minConfidence }
            .sorted { $0.confidence > $1.confidence }
            .prefix(o.top)
            .map { LabelScore(identifier: $0.identifier, confidence: round4(Double($0.confidence))) }

        let saliency: SaliencyResult? = (o.saliency == .off) ? nil : SaliencyResult(
            attention: attention.map { salientRegions($0.results?.first) },
            objectness: objectness.map { salientRegions($0.results?.first) }
        )

        let customResult = custom.map {
            summarizeCustomResults(model: URL(fileURLWithPath: o.modelPath!).lastPathComponent,
                                   results: $0.results ?? [],
                                   minConfidence: o.modelMinConfidence,
                                   top: o.top)
        }

        out.append(ObjectsPage(page: idx + 1, width: p.image.width, height: p.image.height,
                               classifications: Array(labels), saliency: saliency, customModel: customResult))
    }

    let data = try JSONEncoder.pretty.encode(VisionCommandOutput(command: "objects", input: o.inputPath, pages: out))
    try writeData(data, to: o.outPath ?? "-")
}

// MARK: - barcode

/// "VNBarcodeSymbologyQR" -> "qr", "VNBarcodeSymbologyEAN13" -> "ean13"
func shortSymbologyName(_ s: VNBarcodeSymbology) -> String {
    let raw = s.rawValue
    let prefix = "VNBarcodeSymbology"
    return (raw.hasPrefix(prefix) ? String(raw.dropFirst(prefix.count)) : raw).lowercased()
}

func supportedSymbologies() -> [VNBarcodeSymbology] {
    (try? VNDetectBarcodesRequest().supportedSymbologies()) ?? []
}

func listSymbologiesAndExit() -> Never {
    for s in supportedSymbologies() { print(shortSymbologyName(s)) }
    exit(0)
}

func runBarcode(_ o: VisionSubOptions) throws {
    let pages = try loadPagesForVision(path: o.inputPath, pdfDPI: o.pdfDPI)

    var wanted: [VNBarcodeSymbology]? = nil
    if !o.symbologies.isEmpty {
        let byName = Dictionary(supportedSymbologies().map { (shortSymbologyName($0), $0) }, uniquingKeysWith: { a, _ in a })
        var list: [VNBarcodeSymbology] = []
        for name in o.symbologies {
            guard let s = byName[name] else {
                throw NSError(domain: "visionOCR", code: 20, userInfo: [NSLocalizedDescriptionKey:
                    "Unsupported symbology '\(name)'. Run `visionOCR symbologies` to see the names."])
            }
            list.append(s)
        }
        wanted = list
    }

    var out: [BarcodePage] = []
    for (idx, p) in pages.enumerated() {
        let req = VNDetectBarcodesRequest()
        if let w = wanted { req.symbologies = w }
        let handler = VNImageRequestHandler(cgImage: p.image, orientation: p.orientation, options: [:])
        try handler.perform([req])

        let hits: [BarcodeHit] = (req.results ?? []).map { b in
            var b64: String? = nil
            if b.payloadStringValue == nil, #available(macOS 14.0, *) {
                // [GUESS] payloadData は macOS 14 で追加されたと記憶している
                b64 = b.payloadData?.base64EncodedString()
            }
            return BarcodeHit(
                symbology: shortSymbologyName(b.symbology),
                payload: b.payloadStringValue,
                payloadBase64: b64,
                confidence: round4(Double(b.confidence)),
                bbox: RectN(b.boundingBox),
                topLeft: PointN(b.topLeft), topRight: PointN(b.topRight),
                bottomRight: PointN(b.bottomRight), bottomLeft: PointN(b.bottomLeft)
            )
        }
        out.append(BarcodePage(page: idx + 1, width: p.image.width, height: p.image.height, barcodes: hits))
    }

    let data = try JSONEncoder.pretty.encode(VisionCommandOutput(command: "barcode", input: o.inputPath, pages: out))
    try writeData(data, to: o.outPath ?? "-")
}
