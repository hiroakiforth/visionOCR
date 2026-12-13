import Foundation
import Vision
import VisionKit
import NaturalLanguage
import AppKit
import PDFKit
import CoreImage
import CoreImage.CIFilterBuiltins

// MARK: - Output

func writeData(_ data: Data, to path: String) throws {
    if path == "-" {
        FileHandle.standardOutput.write(data)
        if data.last != 0x0A { FileHandle.standardOutput.write("\n".data(using: .utf8)!) }
    } else {
        try data.write(to: URL(fileURLWithPath: path))
    }
}

extension JSONEncoder {
    static var pretty: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }
}


// MARK: - Shared JSON output for non-OCR subcommands

func writeJSON<T: Encodable>(_ value: T, to outPath: String?) throws {
    let data = try JSONEncoder.pretty.encode(value)
    try writeData(data, to: outPath ?? "-")
}
