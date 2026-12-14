import FixtureSupport
import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import ProjectAndAssetSync
import WorkbenchModels

final class ImageMutatorTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ImageMutatorTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    private func extractCgBIPebbleFromOrchardProbeIPA() throws -> Data? {
        let ipaURL = try TestFixtures.orchardProbeIPAURL
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        proc.arguments = ["-p", ipaURL.path, "Payload/OrchardProbe.app/pebble.png"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        try proc.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        return proc.terminationStatus == 0 ? data : nil
    }

    private func parsePNGChunks(_ data: Data) -> [(type: String, payload: Data, crc: UInt32)] {
        let bytes = [UInt8](data)
        var chunks: [(String, Data, UInt32)] = []
        var offset = 8
        while offset + 12 <= bytes.count {
            let len = (Int(bytes[offset]) << 24) | (Int(bytes[offset + 1]) << 16) | (Int(bytes[offset + 2]) << 8) | Int(bytes[offset + 3])
            let type = String(bytes: bytes[(offset + 4)..<(offset + 8)], encoding: .ascii) ?? "????"
            let payload = Data(bytes[(offset + 8)..<(offset + 8 + len)])
            let crcOffset = offset + 8 + len
            let crc = (UInt32(bytes[crcOffset]) << 24) | (UInt32(bytes[crcOffset + 1]) << 16) | (UInt32(bytes[crcOffset + 2]) << 8) | UInt32(bytes[crcOffset + 3])
            chunks.append((type, payload, crc))
            offset += 12 + len
        }
        return chunks
    }

    private func makeSyntheticImage(width: Int, height: Int, uti: CFString, includeTransparentBorder: Bool = false) throws -> Data {
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let idx = (y * width + x) * 4
                if includeTransparentBorder && (x == 0 || y == 0) {
                    pixels[idx] = 0
                    pixels[idx + 1] = 0
                    pixels[idx + 2] = 0
                    pixels[idx + 3] = 0
                } else {
                    pixels[idx] = UInt8((x * 13 + y * 7) % 200 + 25)
                    pixels[idx + 1] = UInt8((x * 5 + y * 19) % 200 + 25)
                    pixels[idx + 2] = UInt8((x * 11 + y * 3) % 200 + 25)
                    pixels[idx + 3] = 255
                }
            }
        }
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let cgImage: CGImage = pixels.withUnsafeMutableBytes { ptr in
            let ctx = CGContext(
                data: ptr.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: bitmapInfo
            )!
            return ctx.makeImage()!
        }
        let out = NSMutableData()
        let dest = CGImageDestinationCreateWithData(out, uti, 1, nil)!
        CGImageDestinationAddImage(dest, cgImage, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return out as Data
    }

    func testPNGContainerMetadataPreservesCgBIAndPixelsWithValidCRC32() throws {
        // 1. Test standard ProbeSource/pebble.png
        let probeURL = TestFixtures.probeSourceURL.appendingPathComponent("pebble.png")
        let stdOriginal = try Data(contentsOf: probeURL)
        let stdMutated = try ImageMutator.mutate(data: stdOriginal, mode: .containerMetadata, seed: "seed-png-1")

        XCTAssertNotEqual(SHA256.hash(data: stdOriginal), SHA256.hash(data: stdMutated))
        let stdOriginalRGBA = try XCTUnwrap(ImageMutator.decodeRGBA(data: stdOriginal))
        let stdMutatedRGBA = try XCTUnwrap(ImageMutator.decodeRGBA(data: stdMutated))
        XCTAssertEqual(stdOriginalRGBA.width, stdMutatedRGBA.width)
        XCTAssertEqual(stdOriginalRGBA.height, stdMutatedRGBA.height)
        XCTAssertEqual(stdOriginalRGBA.pixels, stdMutatedRGBA.pixels)
        XCTAssertEqual(ImageMutator.computeDHash(data: stdOriginal), ImageMutator.computeDHash(data: stdMutated))

        // 2. Test Apple CgBI pebble.png from OrchardProbe.ipa
        do {
            let cgbiOriginal = try XCTUnwrap(extractCgBIPebbleFromOrchardProbeIPA())
            let origChunks = parsePNGChunks(cgbiOriginal)
            XCTAssertEqual(origChunks.first?.type, "CgBI")

            let cgbiMutated = try ImageMutator.mutate(data: cgbiOriginal, mode: .containerMetadata, seed: "seed-cgbi-1")
            XCTAssertNotEqual(cgbiOriginal, cgbiMutated)

            let mutChunks = parsePNGChunks(cgbiMutated)
            XCTAssertEqual(mutChunks.map(\.type), ["CgBI", "IHDR", "IDAT", "tEXt", "IEND"])
            // Verify CgBI, IHDR, IDAT chunks preserved byte-for-byte
            XCTAssertEqual(mutChunks[0].payload, origChunks[0].payload)
            XCTAssertEqual(mutChunks[1].payload, origChunks[1].payload)
            XCTAssertEqual(mutChunks[2].payload, origChunks[2].payload)

            // Verify tEXt CRC32 matches IEEE CRC32
            let textChunk = mutChunks[3]
            var crcInput = Array("tEXt".utf8)
            crcInput.append(contentsOf: textChunk.payload)
            XCTAssertEqual(textChunk.crc, ImageMutator.ieeeCRC32(crcInput))

            // Verify ImageIO decodes CgBI PNG identically after tEXt insertion
            let origDecoded = try XCTUnwrap(ImageMutator.decodeRGBA(data: cgbiOriginal))
            let mutDecoded = try XCTUnwrap(ImageMutator.decodeRGBA(data: cgbiMutated))
            XCTAssertEqual(origDecoded.pixels, mutDecoded.pixels)
            XCTAssertEqual(ImageMutator.computeDHash(data: cgbiOriginal), ImageMutator.computeDHash(data: cgbiMutated))
        }
    }

    func testJPEGAndGIFContainerMetadata() throws {
        // JPEG
        let jpegData = try makeSyntheticImage(width: 32, height: 32, uti: UTType.jpeg.identifier as CFString)
        let mutJPEG = try ImageMutator.mutate(data: jpegData, mode: .containerMetadata, seed: "seed-jpg")
        XCTAssertNotEqual(jpegData, mutJPEG)
        XCTAssertTrue(mutJPEG.suffix(2) == Data([0xFF, 0xD9]))
        XCTAssertNotNil(mutJPEG.range(of: Data([0xFF, 0xFE])))
        XCTAssertEqual(ImageMutator.computeDHash(data: jpegData), ImageMutator.computeDHash(data: mutJPEG))

        // GIF
        let gifData = try makeSyntheticImage(width: 16, height: 16, uti: UTType.gif.identifier as CFString)
        let mutGIF = try ImageMutator.mutate(data: gifData, mode: .containerMetadata, seed: "seed-gif")
        XCTAssertNotEqual(gifData, mutGIF)
        XCTAssertNotNil(mutGIF.range(of: Data([0x21, 0xFE])))
        XCTAssertEqual(ImageMutator.computeDHash(data: gifData), ImageMutator.computeDHash(data: mutGIF))
    }

    func testLSBWatermarkOnPNGAndCgBIPreservesAlpha() throws {
        let pngData = try makeSyntheticImage(width: 32, height: 32, uti: UTType.png.identifier as CFString, includeTransparentBorder: true)
        let origRGBA = try XCTUnwrap(ImageMutator.decodeRGBA(data: pngData))

        let watermarked = try ImageMutator.mutate(
            data: pngData,
            mode: .lsbWatermark,
            seed: "wm-seed",
            watermarkText: "OrchardTag#42"
        )
        XCTAssertNotEqual(pngData, watermarked)
        XCTAssertEqual(ImageMutator.extractLSBWatermark(data: watermarked), "OrchardTag#42")

        let wmRGBA = try XCTUnwrap(ImageMutator.decodeRGBA(data: watermarked))
        for i in stride(from: 3, to: origRGBA.pixels.count, by: 4) {
            XCTAssertEqual(origRGBA.pixels[i], wmRGBA.pixels[i], "Alpha channel must remain unchanged")
        }

        // Also test LSB on CgBI pebble.png (8x8 = 24 bytes capacity)
        do {
            let cgbiOriginal = try XCTUnwrap(extractCgBIPebbleFromOrchardProbeIPA())
            let wmCgbi = try ImageMutator.mutate(data: cgbiOriginal, mode: .lsbWatermark, seed: "wm-cgbi", watermarkText: "Orchard")
            XCTAssertEqual(ImageMutator.extractLSBWatermark(data: wmCgbi), "Orchard")
        }
    }

    func testPixelPerturbationBoundedPreservesTransparentAndSkipsAPNG() throws {
        let pngData = try makeSyntheticImage(width: 24, height: 24, uti: UTType.png.identifier as CFString, includeTransparentBorder: true)
        let origRGBA = try XCTUnwrap(ImageMutator.decodeRGBA(data: pngData))

        let perturbedA = try ImageMutator.mutate(data: pngData, mode: .pixelPerturbation, seed: "perturb-1", pixelStdDev: 2.0)
        let perturbedA2 = try ImageMutator.mutate(data: pngData, mode: .pixelPerturbation, seed: "perturb-1", pixelStdDev: 2.0)
        let perturbedB = try ImageMutator.mutate(data: pngData, mode: .pixelPerturbation, seed: "perturb-2", pixelStdDev: 2.0)

        XCTAssertEqual(perturbedA, perturbedA2)
        XCTAssertNotEqual(perturbedA, perturbedB)
        XCTAssertNotEqual(pngData, perturbedA)

        let pRGBA = try XCTUnwrap(ImageMutator.decodeRGBA(data: perturbedA))
        for idx in stride(from: 0, to: origRGBA.pixels.count, by: 4) {
            let a = origRGBA.pixels[idx + 3]
            XCTAssertEqual(pRGBA.pixels[idx + 3], a)
            if a == 0 {
                XCTAssertEqual(pRGBA.pixels[idx], 0)
                XCTAssertEqual(pRGBA.pixels[idx + 1], 0)
                XCTAssertEqual(pRGBA.pixels[idx + 2], 0)
            } else {
                for c in 0..<3 {
                    let diff = abs(Int(pRGBA.pixels[idx + c]) - Int(origRGBA.pixels[idx + c]))
                    XCTAssertLessThanOrEqual(diff, 2)
                }
            }
        }

        // Build synthetic 2-frame APNG and verify ImageMutator skips LSB and pixel perturbation
        let frame1 = try makeSyntheticImage(width: 8, height: 8, uti: UTType.png.identifier as CFString)
        let src1 = CGImageSourceCreateWithData(frame1 as CFData, nil)!
        let img1 = CGImageSourceCreateImageAtIndex(src1, 0, nil)!
        let apngOut = NSMutableData()
        let apngDest = CGImageDestinationCreateWithData(apngOut, UTType.png.identifier as CFString, 2, nil)!
        CGImageDestinationAddImage(apngDest, img1, nil)
        CGImageDestinationAddImage(apngDest, img1, nil)
        XCTAssertTrue(CGImageDestinationFinalize(apngDest))
        let apngData = apngOut as Data

        XCTAssertTrue(ImageMutator.isAnimatedImage(data: apngData))
        let skippedLSB = try ImageMutator.mutate(data: apngData, mode: .lsbWatermark, seed: "apng", watermarkText: "hi")
        let skippedPerturb = try ImageMutator.mutate(data: apngData, mode: .pixelPerturbation, seed: "apng", pixelStdDev: 2.0)
        XCTAssertEqual(skippedLSB, apngData)
        XCTAssertEqual(skippedPerturb, apngData)
    }

    func testLowAlphaLSBWatermarkFidelity() throws {
        // Construct a 16x16 image where every pixel is semi-transparent (alpha = 10, premul RGB = 10),
        // forcing the nonZeroAlphaOffsets fallback and exercising `val > alpha` bit-preserving clamping.
        let width = 16
        let height = 16
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for i in 0..<(width * height) {
            let base = i * 4
            pixels[base] = 10
            pixels[base + 1] = 10
            pixels[base + 2] = 10
            pixels[base + 3] = 10
        }
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let cgImage: CGImage = pixels.withUnsafeMutableBytes { ptr in
            CGContext(
                data: ptr.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: bitmapInfo
            )!.makeImage()!
        }
        let out = NSMutableData()
        let dest = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, cgImage, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))

        let watermarked = try ImageMutator.mutate(
            data: out as Data,
            mode: .lsbWatermark,
            seed: "low-alpha",
            watermarkText: "LowAlphaOK#99"
        )
        XCTAssertEqual(ImageMutator.extractLSBWatermark(data: watermarked), "LowAlphaOK#99")
    }
}
