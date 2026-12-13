import Foundation
import ArgumentParser
import CoreGraphics

/// `visionOCR faces` : 顔検出。処理本体は Faces.swift (顔スレッドの実装をそのまま移植)。
struct FacesCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "faces",
        abstract: "顔検出 (位置・向き・ランドマーク・撮影品質・切り出し)"
    )

    @OptionGroup var io: InputOptions

    @Option var landmarks: OnOff = .on
    @Option var quality: OnOff = .on
    @Option(name: .customLong("crop-dir"), help: "指定すると各顔を画像で切り出して保存") var cropDir: String?
    @Option(name: .customLong("crop-padding")) var cropPadding: Double = 0.20
    @Option(name: .customLong("crop-format"), help: "jpg|png") var cropFormat: String = "jpg"
    @Option(name: .customLong("min-confidence")) var minConfidence: Double = 0.0

    func validate() throws {
        guard ["jpg", "jpeg", "png"].contains(cropFormat.lowercased()) else {
            throw ValidationError("--crop-format は jpg|png")
        }
    }

    func run() async throws {
        var o = FacesOptions()
        o.inputPath = io.inputPath
        o.outPath = io.out
        o.landmarks = landmarks.value
        o.quality = quality.value
        o.cropDir = cropDir
        o.cropPadding = max(0, cropPadding)
        o.cropFormat = cropFormat.lowercased() == "png" ? "png" : "jpg"
        o.pdfDPI = CGFloat(io.pdfDPI)
        o.minConfidence = minConfidence

        // 写真は EXIF の向きを反映して読む (readImageUpright)。PDF は共通のレンダラ。
        let images: [CGImage] = isPDF(o.inputPath)
            ? try loadPageImages(path: o.inputPath, pdfDPI: o.pdfDPI)
            : [try readImageUpright(path: o.inputPath)]
        let baseName = ((o.inputPath as NSString).lastPathComponent as NSString).deletingPathExtension

        var pages: [FacePageOut] = []
        for (i, img) in images.enumerated() {
            pages.append(try detectFaces(in: img, pageIndex: i, opts: o, baseName: baseName))
        }
        let bundle = FacesBundle(command: "faces", input: o.inputPath,
                                 landmarks: o.landmarks, quality: o.quality,
                                 cropDir: o.cropDir, cropPadding: o.cropPadding,
                                 pages: pages)
        try writeJSON(bundle, to: o.outPath)
        let total = pages.reduce(0) { $0 + $1.faces.count }
        fputs("faces: \(total) face(s) in \(pages.count) page(s)\n", stderr)
    }
}
