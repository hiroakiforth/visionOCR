import Foundation
import ArgumentParser

@main
struct VisionOCR: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "visionOCR",
        abstract: "macOS Vision フレームワークを使った画像解析コマンド集",
        subcommands: [OCRCommand.self, FacesCommand.self, ObjectsCommand.self, BarcodeCommand.self, SymbologiesCommand.self],
        // サブコマンド省略時は ocr として動く (既存の `visionOCR --input ...` 呼び出しとの互換)
        defaultSubcommand: OCRCommand.self
    )
}
