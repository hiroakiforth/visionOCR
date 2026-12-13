import Foundation
import ArgumentParser
import CoreGraphics

/// 全サブコマンド共通の入出力オプション。
/// 従来どおり `--input <path>` と位置引数 `<path>` の両方を受け付けます。
struct InputOptions: ParsableArguments {
    @Option(name: .customLong("input"), help: "入力画像またはPDFのパス")
    var inputOption: String?

    @Argument(help: "入力画像またはPDFのパス (--input の代わり)")
    var inputPositional: String?

    @Option(name: .customLong("out"), help: "出力先。省略または - で標準出力")
    var out: String?

    @Option(name: .customLong("pdf-dpi"), help: "PDFをラスタライズするDPI")
    var pdfDPI: Double = 220

    var inputPath: String { inputOption ?? inputPositional ?? "" }

    func validate() throws {
        if inputOption == nil && inputPositional == nil {
            throw ValidationError("入力ファイルを --input または位置引数で指定してください。")
        }
        if inputOption != nil && inputPositional != nil {
            throw ValidationError("--input と位置引数は同時に指定できません。")
        }
    }

    func loadPages() throws -> [CGImage] {
        try loadPageImages(path: inputPath, pdfDPI: CGFloat(pdfDPI))
    }
}

/// 従来の on|off|true|false|1|0|yes|no 形式をそのまま受け付けるための型。
struct OnOff: ExpressibleByArgument {
    let value: Bool
    init?(argument: String) {
        switch argument.lowercased() {
        case "on", "true", "1", "yes": value = true
        case "off", "false", "0", "no": value = false
        default: return nil
        }
    }
    init(_ value: Bool) { self.value = value }
    static let on = OnOff(true)
    static let off = OnOff(false)
    static var allValueStrings: [String] { ["on", "off"] }
    var defaultValueDescription: String { value ? "on" : "off" }
}
