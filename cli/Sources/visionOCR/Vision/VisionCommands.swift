import Foundation
import Vision
import ArgumentParser
import CoreGraphics

// `visionOCR objects` / `visionOCR barcode`。処理本体は VisionObjects.swift
// (物体・バーコードスレッドの実装をそのまま移植)。

extension SaliencyMode: ExpressibleByArgument {}

struct ObjectsCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "objects",
        abstract: "画像分類 + 注目領域 (saliency) + 任意の Core ML モデル"
    )

    @OptionGroup var io: InputOptions

    @Option(help: "分類ラベルの最大数") var top: Int = 10
    @Option(name: .customLong("min-confidence")) var minConfidence: Double = 0.1
    @Option(help: "off|attention|objectness|both") var saliency: SaliencyMode = .both
    @Option(help: "Core ML モデル (.mlmodel / .mlmodelc / .mlpackage)") var model: String?
    @Option(name: .customLong("model-min-confidence")) var modelMinConfidence: Double = 0.0
    @Option(name: .customLong("model-crop"), help: "fill|fit|center") var modelCrop: String = "fill"

    func validate() throws {
        guard top > 0 else { throw ValidationError("--top は正の整数") }
        guard ["fill", "fit", "center"].contains(modelCrop) else { throw ValidationError("--model-crop は fill|fit|center") }
    }

    func run() async throws {
        var o = VisionSubOptions()
        o.inputPath = io.inputPath
        o.outPath = io.out
        o.pdfDPI = CGFloat(io.pdfDPI)
        o.top = top
        o.minConfidence = minConfidence
        o.saliency = saliency
        o.modelPath = model
        o.modelMinConfidence = modelMinConfidence
        switch modelCrop {
        case "fit": o.modelCrop = .scaleFit
        case "center": o.modelCrop = .centerCrop
        default: o.modelCrop = .scaleFill
        }
        try runObjects(o)
    }
}

struct BarcodeCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "barcode",
        abstract: "バーコード / QR コードの読み取り"
    )

    @OptionGroup var io: InputOptions

    @Option(help: "カンマ区切り (例: qr,ean13)。省略時は全種類") var symbologies: String = ""

    func run() async throws {
        var o = VisionSubOptions()
        o.inputPath = io.inputPath
        o.outPath = io.out
        o.pdfDPI = CGFloat(io.pdfDPI)
        o.symbologies = symbologies.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }
        try runBarcode(o)
    }
}

/// `visionOCR symbologies` : 対応バーコード種類の一覧
/// (旧 `barcode --list-symbologies` は入力必須の InputOptions と相性が悪いため別コマンドに [推測])
struct SymbologiesCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "symbologies",
        abstract: "barcode で指定できる種類の一覧"
    )
    func run() throws {
        for s in supportedSymbologies() { print(shortSymbologyName(s)) }
    }
}
