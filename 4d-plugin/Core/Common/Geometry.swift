import Foundation
import Vision
import VisionKit
import NaturalLanguage
import AppKit
import PDFKit
import CoreImage
import CoreImage.CIFilterBuiltins

// Shared geometry types (moved unchanged from main.swift)

// MARK: - Codable helpers

struct RectN: Codable {
    let x: Double
    let y: Double
    let w: Double
    let h: Double

    init(_ r: CGRect) {
        x = Double(r.origin.x)
        y = Double(r.origin.y)
        w = Double(r.size.width)
        h = Double(r.size.height)
    }

    var cgRect: CGRect { CGRect(x: x, y: y, width: w, height: h) }
}

struct PointN: Codable {
    let x: Double
    let y: Double
    init(_ p: CGPoint) { x = Double(p.x); y = Double(p.y) }
}

struct DocumentQuad: Codable {
    // normalized (0..1) in Vision coordinates (origin bottom-left)
    let topLeft: PointN
    let topRight: PointN
    let bottomRight: PointN
    let bottomLeft: PointN
}

