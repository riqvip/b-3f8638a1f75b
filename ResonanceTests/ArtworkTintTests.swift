import Foundation
import XCTest
@testable import Resonance

final class ArtworkTintTests: XCTestCase {
    private func luminance(_ hex: String) -> Double? {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        func linear(_ c: Double) -> Double {
            c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        let r = linear(Double((v >> 16) & 0xff) / 255)
        let g = linear(Double((v >> 8) & 0xff) / 255)
        let b = linear(Double(v & 0xff) / 255)
        return 0.2126 * r + 0.7152 * g + 0.0722 * b
    }

    private func contrastWithWhite(_ hex: String) -> Double {
        guard let l = luminance(hex) else { return 0 }
        return 1.05 / (l + 0.05)
    }

    func testArtworkTintGuaranteesWhiteTextContrast() throws {
        for input in ["#ffffff", "#d3d3d3", "#ffff00", "#00008b"] {
            let out = try XCTUnwrap(ArtworkTint.adjustedHex(input), "\(input) should parse")
            XCTAssertGreaterThanOrEqual(contrastWithWhite(out), 4.5, "\(input) → \(out)")
            XCTAssertLessThanOrEqual(try XCTUnwrap(luminance(out)), ArtworkTint.maxLuminance)
        }
    }

    func testArtworkTintKeepsHueAndSaturationAndDarkensGreys() throws {
        let yellow = try XCTUnwrap(ArtworkTint.adjustedHex("#ffff00"))
        let value = try XCTUnwrap(UInt32(yellow.dropFirst(), radix: 16))
        XCTAssertEqual((value >> 16) & 0xff, (value >> 8) & 0xff, "yellow keeps its hue and saturation")
        XCTAssertEqual(value & 0xff, 0)
        XCTAssertEqual(ArtworkTint.adjustedHex("#00008b"), "#00008b", "already dark colours are left alone")
        XCTAssertEqual(ArtworkTint.adjustedHex("#ffffff"), ArtworkTint.neutralHex)
        XCTAssertEqual(ArtworkTint.adjustedHex("#d3d3d3"), ArtworkTint.neutralHex)
        XCTAssertNil(ArtworkTint.adjustedHex("not-a-colour"))
    }
}
