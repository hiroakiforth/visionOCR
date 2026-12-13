import Foundation
import Vision
import VisionKit
import NaturalLanguage
import AppKit
import PDFKit
import CoreImage
import CoreImage.CIFilterBuiltins

// Image / PDF loading (moved unchanged from main.swift)

// MARK: - File helpers

func isPDF(_ path: String) -> Bool { path.lowercased().hasSuffix(".pdf") }

func readImage(path: String) throws -> CGImage {
    // NSImage.size はポイント単位のため、Retina画像やdpiメタデータ付きスキャンで
    // ダウンサンプルされた表現を返すことがある。CGImageSourceでフル解像度を取得する。
    let url = URL(fileURLWithPath: path) as CFURL
    guard let src = CGImageSourceCreateWithURL(url, nil) else {
        throw NSError(domain: "visionOCR", code: 1, userInfo: [NSLocalizedDescriptionKey: "Cannot load image: \(path)"])
    }
    // kCGImageSourceShouldCacheImmediately: デコードを即時実行 (OCR前提なのでどのみち必要)
    let opts: [CFString: Any] = [kCGImageSourceShouldCacheImmediately: true]
    guard let cg = CGImageSourceCreateImageAtIndex(src, 0, opts as CFDictionary) else {
        throw NSError(domain: "visionOCR", code: 2, userInfo: [NSLocalizedDescriptionKey: "Cannot decode image: \(path)"])
    }
    return cg
}

func renderPDFPages(path: String, dpi: CGFloat) throws -> [CGImage] {
    let url = URL(fileURLWithPath: path)
    guard let pdf = PDFDocument(url: url) else {
        throw NSError(domain: "visionOCR", code: 3, userInfo: [NSLocalizedDescriptionKey: "Cannot open PDF: \(path)"])
    }

    var images: [CGImage] = []
    for pageIndex in 0..<pdf.pageCount {
        guard let page = pdf.page(at: pageIndex), let pageRef = page.pageRef else {
            fputs("warning: skipped PDF page \(pageIndex + 1) (cannot access page)\n", stderr)
            continue
        }
        // cropBox = 表示領域 (mediaBoxはトンボ等を含むことがある)
        let bounds = page.bounds(for: .cropBox)

        // page.rotation (90/270) の場合は出力の縦横を入れ替える
        let rotated = (page.rotation % 180) != 0
        let displayW = rotated ? bounds.height : bounds.width
        let displayH = rotated ? bounds.width : bounds.height

        let scale = dpi / 72.0
        let width = Int((displayW * scale).rounded())
        let height = Int((displayH * scale).rounded())
        guard width > 0, height > 0 else {
            fputs("warning: skipped PDF page \(pageIndex + 1) (zero-size page)\n", stderr)
            continue
        }

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            fputs("warning: skipped PDF page \(pageIndex + 1) (cannot create context)\n", stderr)
            continue
        }

        ctx.interpolationQuality = .high
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        ctx.saveGState()
        // getDrawingTransform が cropBox の原点オフセットとページ回転を吸収する。
        // CGBitmapContext は左下原点なので上下反転は不要 (drawPDFPage はPDF座標系で描画)。
        let target = CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height))
        let transform = pageRef.getDrawingTransform(.cropBox, rect: target, rotate: 0, preserveAspectRatio: true)
        ctx.concatenate(transform)
        ctx.drawPDFPage(pageRef)
        ctx.restoreGState()

        if let img = ctx.makeImage() { images.append(img) }
    }
    return images
}

// MARK: - Shared page loader

/// 画像なら1枚、PDFなら全ページをレンダリングして返す (ocr の main 本体と同じ分岐)。
func loadPageImages(path: String, pdfDPI: CGFloat) throws -> [CGImage] {
    if isPDF(path) {
        let pages = try renderPDFPages(path: path, dpi: pdfDPI)
        if pages.isEmpty {
            throw NSError(domain: "visionOCR", code: 10, userInfo: [NSLocalizedDescriptionKey: "No pages rendered from PDF."])
        }
        return pages
    }
    return [try readImage(path: path)]
}

/// Vision リクエストを1枚の画像で実行する。
func performVision(_ requests: [VNRequest], on cgImage: CGImage) throws {
    let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
    try handler.perform(requests)
}
