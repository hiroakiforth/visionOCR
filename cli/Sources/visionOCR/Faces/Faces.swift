import Foundation
import Vision
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

// ============================================================
// visionOCR faces  (draft v1)
// - VNDetectFaceRectanglesRequest   : bbox, confidence, roll/yaw/pitch
// - VNDetectFaceLandmarksRequest    : 76-point landmark regions (optional)
// - VNDetectFaceCaptureQualityRequest: capture quality 0..1 (optional)
// - Optional face crop saving (--crop-dir)
//
// Coordinates: normalized 0..1, origin bottom-left (same as OCR output).
// Depends on main.swift: RectN, PointN, renderPDFPages, isPDF, iou, JSONEncoder.pretty
//
// [推測] マーク = 実機 (macOS) で未検証の箇所。
// ============================================================

struct FaceLandmarksOut: Codable {
    let confidence: Double
    /// region name -> points (normalized to the whole image, origin bottom-left)
    let regions: [String: [PointN]]
}

struct FaceOut: Codable {
    let index: Int
    let bbox: RectN
    let confidence: Double
    let roll: Double?      // radians
    let yaw: Double?       // radians
    let pitch: Double?     // radians (macOS 12+)
    let captureQuality: Double?
    let landmarks: FaceLandmarksOut?
    let cropPath: String?
}

struct FacePageOut: Codable {
    let pageIndex: Int
    let width: Int
    let height: Int
    let faces: [FaceOut]
}

struct FacesBundle: Codable {
    let command: String
    let input: String
    let landmarks: Bool
    let quality: Bool
    let cropDir: String?
    let cropPadding: Double
    let pages: [FacePageOut]
}

struct FacesOptions {
    var inputPath: String = ""
    var outPath: String? = nil
    var landmarks: Bool = true
    var quality: Bool = true
    var cropDir: String? = nil
    var cropPadding: Double = 0.20
    var cropFormat: String = "jpg"   // jpg | png
    var pdfDPI: CGFloat = 220
    var minConfidence: Double = 0.0
}

// (argv parsing removed: options now come from FacesCommand)

/// EXIF の向きを反映した「正立」画像を読み込む。
/// readImage() は向きを無視するため、スマホ写真で顔が横倒しになり検出漏れになる。
/// [推測] サムネイルAPIを最大辺=元サイズで呼ぶと、フル解像度で向き補正済みの画像が得られる。
func readImageUpright(path: String) throws -> CGImage {
    let url = URL(fileURLWithPath: path) as CFURL
    guard let src = CGImageSourceCreateWithURL(url, nil) else {
        throw NSError(domain: "visionOCR", code: 101, userInfo: [NSLocalizedDescriptionKey: "Cannot load image: \(path)"])
    }
    var maxSide = 0
    if let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] {
        let w = (props[kCGImagePropertyPixelWidth] as? Int) ?? 0
        let h = (props[kCGImagePropertyPixelHeight] as? Int) ?? 0
        maxSide = max(w, h)
    }
    var opts: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceShouldCacheImmediately: true,
    ]
    if maxSide > 0 { opts[kCGImageSourceThumbnailMaxPixelSize] = maxSide }
    guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else {
        throw NSError(domain: "visionOCR", code: 102, userInfo: [NSLocalizedDescriptionKey: "Cannot decode image: \(path)"])
    }
    return cg
}

/// 顔ランドマーク領域 (顔bbox基準の正規化座標) を画像全体の正規化座標に変換
func landmarkPointsInImage(_ region: VNFaceLandmarkRegion2D?, faceBox: CGRect) -> [PointN]? {
    guard let region = region, region.pointCount > 0 else { return nil }
    return region.normalizedPoints.map { p in
        PointN(CGPoint(x: faceBox.origin.x + CGFloat(p.x) * faceBox.width,
                       y: faceBox.origin.y + CGFloat(p.y) * faceBox.height))
    }
}

func landmarksOut(_ lm: VNFaceLandmarks2D?, faceBox: CGRect) -> FaceLandmarksOut? {
    guard let lm = lm else { return nil }
    let named: [(String, VNFaceLandmarkRegion2D?)] = [
        ("faceContour", lm.faceContour),
        ("leftEye", lm.leftEye), ("rightEye", lm.rightEye),
        ("leftEyebrow", lm.leftEyebrow), ("rightEyebrow", lm.rightEyebrow),
        ("leftPupil", lm.leftPupil), ("rightPupil", lm.rightPupil),
        ("nose", lm.nose), ("noseCrest", lm.noseCrest), ("medianLine", lm.medianLine),
        ("outerLips", lm.outerLips), ("innerLips", lm.innerLips),
    ]
    var regions: [String: [PointN]] = [:]
    for (name, r) in named {
        if let pts = landmarkPointsInImage(r, faceBox: faceBox) { regions[name] = pts }
    }
    return FaceLandmarksOut(confidence: Double(lm.confidence), regions: regions)
}

/// 入力の顔に対応する結果を bbox の IoU で探す。
/// [推測] inputFaceObservations を渡した場合の結果順序が入力順と一致する保証が
/// ドキュメント上明記されていないため、順序ではなく IoU で突き合わせる。
func matchFace(_ box: CGRect, in obs: [VNFaceObservation]) -> VNFaceObservation? {
    var best: (VNFaceObservation, Double)? = nil
    for o in obs {
        let s = iou(box, o.boundingBox)
        if s > (best?.1 ?? 0.3) { best = (o, s) }
    }
    return best?.0
}

/// Vision 正規化 bbox (左下原点) → CGImage ピクセル矩形 (左上原点) + パディング
func facePixelRect(_ box: CGRect, padding: Double, width: Int, height: Int) -> CGRect {
    let W = CGFloat(width), H = CGFloat(height)
    let padX = box.width * CGFloat(padding), padY = box.height * CGFloat(padding)
    let nx = box.origin.x - padX
    let ny = box.origin.y - padY
    let nw = box.width + padX * 2
    let nh = box.height + padY * 2
    let r = CGRect(x: nx * W, y: (1 - ny - nh) * H, width: nw * W, height: nh * H)
    return r.integral.intersection(CGRect(x: 0, y: 0, width: W, height: H))
}

func saveFaceCrop(_ img: CGImage, to path: String, format: String) throws {
    let url = URL(fileURLWithPath: path) as CFURL
    let type = (format == "png") ? UTType.png.identifier : UTType.jpeg.identifier
    guard let dest = CGImageDestinationCreateWithURL(url, type as CFString, 1, nil) else {
        throw NSError(domain: "visionOCR", code: 103, userInfo: [NSLocalizedDescriptionKey: "Cannot create crop file: \(path)"])
    }
    let props: [CFString: Any] = (format == "png") ? [:] : [kCGImageDestinationLossyCompressionQuality: 0.92]
    CGImageDestinationAddImage(dest, img, props as CFDictionary)
    guard CGImageDestinationFinalize(dest) else {
        throw NSError(domain: "visionOCR", code: 104, userInfo: [NSLocalizedDescriptionKey: "Cannot write crop file: \(path)"])
    }
}

func detectFaces(in image: CGImage, pageIndex: Int, opts: FacesOptions, baseName: String) throws -> FacePageOut {
    let handler = VNImageRequestHandler(cgImage: image, options: [:])

    // 1) 顔矩形
    let rectReq = VNDetectFaceRectanglesRequest()
    try handler.perform([rectReq])
    let faces = (rectReq.results ?? [])
        .filter { Double($0.confidence) >= opts.minConfidence }
        // 左上から右下へ並べる (Vision座標は左下原点なので y は降順)
        .sorted { a, b in
            let ay = a.boundingBox.midY, by = b.boundingBox.midY
            if abs(ay - by) > 0.05 { return ay > by }
            return a.boundingBox.minX < b.boundingBox.minX
        }

    // 2) ランドマーク / 品質 (検出済みの顔を入力として渡す)
    var landmarkObs: [VNFaceObservation] = []
    var qualityObs: [VNFaceObservation] = []
    if !faces.isEmpty && (opts.landmarks || opts.quality) {
        var reqs: [VNRequest] = []
        let lmReq = VNDetectFaceLandmarksRequest()
        let qReq = VNDetectFaceCaptureQualityRequest()
        if opts.landmarks { lmReq.inputFaceObservations = faces; reqs.append(lmReq) }
        if opts.quality { qReq.inputFaceObservations = faces; reqs.append(qReq) }
        try handler.perform(reqs)
        landmarkObs = lmReq.results ?? []
        qualityObs = qReq.results ?? []
    }

    // 3) 出力 + 切り抜き
    if let dir = opts.cropDir {
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    }
    var out: [FaceOut] = []
    for (idx, f) in faces.enumerated() {
        let box = f.boundingBox
        let lm = opts.landmarks ? landmarksOut(matchFace(box, in: landmarkObs)?.landmarks, faceBox: box) : nil
        let q = opts.quality ? matchFace(box, in: qualityObs)?.faceCaptureQuality.map(Double.init) : nil

        var cropPath: String? = nil
        if let dir = opts.cropDir {
            let r = facePixelRect(box, padding: opts.cropPadding, width: image.width, height: image.height)
            if !r.isNull, r.width >= 1, r.height >= 1, let crop = image.cropping(to: r) {
                let name = "\(baseName)_p\(pageIndex + 1)_face\(idx + 1).\(opts.cropFormat)"
                let path = (dir as NSString).appendingPathComponent(name)
                try saveFaceCrop(crop, to: path, format: opts.cropFormat)
                cropPath = path
            }
        }

        out.append(FaceOut(
            index: idx,
            bbox: RectN(box),
            confidence: Double(f.confidence),
            roll: f.roll?.doubleValue,
            yaw: f.yaw?.doubleValue,
            pitch: f.pitch?.doubleValue,
            captureQuality: q,
            landmarks: lm,
            cropPath: cropPath
        ))
    }
    return FacePageOut(pageIndex: pageIndex, width: image.width, height: image.height, faces: out)
}

