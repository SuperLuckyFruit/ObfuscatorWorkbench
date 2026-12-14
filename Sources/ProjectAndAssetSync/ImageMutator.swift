import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import ProfileStore
import UniformTypeIdentifiers
import WorkbenchModels
import zlib

public struct ImageMutator: Sendable {
    public init() {}

    // MARK: - Public Mutation APIs

    public static func mutate(
        data: Data,
        mode: ImageMutationMode,
        seed: String,
        watermarkText: String? = nil,
        pixelStdDev: Double = 2.0
    ) throws -> Data {
        switch mode {
        case .containerMetadata:
            return try mutateContainerMetadata(data: data, seed: seed)
        case .lsbWatermark:
            let payload = watermarkText ?? "obf:\(shortSeedTag(seed))"
            return try mutateLSBWatermark(data: data, watermark: payload)
        case .pixelPerturbation:
            return try mutatePixelPerturbation(data: data, seed: seed, stdDev: pixelStdDev)
        }
    }

    @discardableResult
    public static func mutateFile(
        at fileURL: URL,
        mode: ImageMutationMode,
        seed: String,
        watermarkText: String? = nil,
        pixelStdDev: Double = 2.0
    ) throws -> Bool {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            throw WorkbenchError.fileNotFound(fileURL.path)
        }
        let original = try Data(contentsOf: fileURL)
        let mutated = try mutate(
            data: original,
            mode: mode,
            seed: seed,
            watermarkText: watermarkText,
            pixelStdDev: pixelStdDev
        )
        if mutated != original {
            try mutated.write(to: fileURL, options: [.atomic])
            return true
        }
        return false
    }

    // MARK: - Decode & dHash Helpers

    public static func decodeRGBA(data: Data) -> (width: Int, height: Int, pixels: [UInt8])? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }
        let width = cgImage.width
        let height = cgImage.height
        guard width > 0, height > 0 else { return nil }

        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue

        let drawn = pixels.withUnsafeMutableBytes { rawPtr -> Bool in
            guard let baseAddress = rawPtr.baseAddress,
                  let context = CGContext(
                    data: baseAddress,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: bytesPerRow,
                    space: colorSpace,
                    bitmapInfo: bitmapInfo
                  ) else {
                return false
            }
            context.interpolationQuality = .none
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        return (width, height, pixels)
    }

    public static func computeDHash(data: Data) -> UInt64? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }
        let width = 9
        let height = 8
        var gray = [UInt8](repeating: 0, count: width * height)
        let colorSpace = CGColorSpaceCreateDeviceGray()
        let bitmapInfo = CGImageAlphaInfo.none.rawValue

        let drawn = gray.withUnsafeMutableBytes { rawPtr -> Bool in
            guard let baseAddress = rawPtr.baseAddress,
                  let context = CGContext(
                    data: baseAddress,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: width,
                    space: colorSpace,
                    bitmapInfo: bitmapInfo
                  ) else {
                return false
            }
            context.interpolationQuality = .medium
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }

        var hash: UInt64 = 0
        for y in 0..<8 {
            for x in 0..<8 {
                let left = gray[y * 9 + x]
                let right = gray[y * 9 + x + 1]
                if left > right {
                    hash |= (1 << UInt64(y * 8 + x))
                }
            }
        }
        return hash
    }

    public static func isAnimatedImage(data: Data) -> Bool {
        if isPNG(data), pngHasChunk(data, chunkType: "acTL") {
            return true
        }
        if let source = CGImageSourceCreateWithData(data as CFData, nil) {
            return CGImageSourceGetCount(source) > 1
        }
        return false
    }

    // MARK: - Container Metadata Mutation (PNG / JPEG / GIF)

    private static func mutateContainerMetadata(data: Data, seed: String) throws -> Data {
        if isPNG(data) {
            return try insertPNGTextChunk(data: data, keyword: "Comment", text: "obf:\(shortSeedTag(seed))")
        }
        if isJPEG(data) {
            return try insertJPEGCommentSegment(data: data, comment: "obf:\(shortSeedTag(seed))")
        }
        if isGIF(data) {
            return try insertGIFCommentExtension(data: data, comment: "obf:\(shortSeedTag(seed))")
        }
        if isWebP(data) {
            return try insertWebPMetadataChunk(data: data, comment: "obf:\(shortSeedTag(seed))")
        }
        throw WorkbenchError.unsupportedFormat("Unsupported image container format for metadata mutation")
    }

    private static let pngSignature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]

    public static func isPNG(_ data: Data) -> Bool {
        data.count >= 8 && Array(data.prefix(8)) == pngSignature
    }

    public static func isJPEG(_ data: Data) -> Bool {
        data.count >= 2 && data[data.startIndex] == 0xFF && data[data.index(after: data.startIndex)] == 0xD8
    }

    public static func isGIF(_ data: Data) -> Bool {
        guard data.count >= 6 else { return false }
        let header = String(decoding: data.prefix(6), as: UTF8.self)
        return header == "GIF87a" || header == "GIF89a"
    }

    public static func isWebP(_ data: Data) -> Bool {
        guard data.count >= 12 else { return false }
        let bytes = [UInt8](data.prefix(12))
        return bytes[0] == 0x52 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x46 // "RIFF"
            && bytes[8] == 0x57 && bytes[9] == 0x45 && bytes[10] == 0x42 && bytes[11] == 0x50 // "WEBP"
    }

    /// Appends a valid RIFF `ICMT` metadata chunk to a WebP container and updates the RIFF file size header.
    private static func insertWebPMetadataChunk(data: Data, comment: String) throws -> Data {
        guard isWebP(data) else {
            throw WorkbenchError.unsupportedFormat("Invalid WebP RIFF header")
        }
        var output = data
        // Ensure existing RIFF body is even-padded before appending a new RIFF chunk.
        if (output.count & 1) != 0 {
            output.append(0x00)
        }
        var payload = Array(comment.utf8)
        payload.append(0x00) // NUL-terminated comment payload
        let chunkSize = UInt32(payload.count)
        let fourCC: [UInt8] = [0x49, 0x43, 0x4D, 0x54] // "ICMT"
        output.append(contentsOf: fourCC)
        output.append(UInt8(chunkSize & 0xFF))
        output.append(UInt8((chunkSize >> 8) & 0xFF))
        output.append(UInt8((chunkSize >> 16) & 0xFF))
        output.append(UInt8((chunkSize >> 24) & 0xFF))
        output.append(contentsOf: payload)
        if (payload.count & 1) != 0 {
            output.append(0x00)
        }

        // Update RIFF chunk size at bytes 4..<8 (little-endian UInt32 = totalBytes - 8).
        let riffSize = UInt32(output.count - 8)
        output[output.startIndex + 4] = UInt8(riffSize & 0xFF)
        output[output.startIndex + 5] = UInt8((riffSize >> 8) & 0xFF)
        output[output.startIndex + 6] = UInt8((riffSize >> 16) & 0xFF)
        output[output.startIndex + 7] = UInt8((riffSize >> 24) & 0xFF)

        guard decodeRGBA(data: output) != nil else {
            throw WorkbenchError.unsupportedFormat("Mutated WebP failed ImageIO RGBA decode validation")
        }
        return output
    }

    private static func pngHasChunk(_ data: Data, chunkType: String) -> Bool {
        let bytes = [UInt8](data)
        var offset = 8
        let target = Array(chunkType.utf8)
        while offset + 12 <= bytes.count {
            let length = Int(readUInt32BE(bytes, at: offset))
            let typeStart = offset + 4
            guard offset + 12 + length <= bytes.count else { break }
            if Array(bytes[typeStart..<(typeStart + 4)]) == target {
                return true
            }
            offset += 12 + length
        }
        return false
    }

    /// Inserts a PNG `tEXt` chunk right before `IEND`, preserving `CgBI`, `IHDR`, `IDAT`, etc. untouched.
    private static func insertPNGTextChunk(data: Data, keyword: String, text: String) throws -> Data {
        let bytes = [UInt8](data)
        guard bytes.count >= 8 && Array(bytes[0..<8]) == pngSignature else {
            throw WorkbenchError.unsupportedFormat("Invalid PNG signature")
        }

        var output = Data()
        output.reserveCapacity(bytes.count + 64)
        output.append(contentsOf: pngSignature)

        let cleanKeyword = String(keyword.prefix(79))
        var chunkPayload = [UInt8](cleanKeyword.utf8)
        chunkPayload.append(0x00)
        chunkPayload.append(contentsOf: text.utf8)

        let textChunk = buildPNGChunk(type: [0x74, 0x45, 0x58, 0x74], payload: chunkPayload) // "tEXt"

        var offset = 8
        var inserted = false
        while offset + 12 <= bytes.count {
            let length = Int(readUInt32BE(bytes, at: offset))
            let totalChunkLen = 12 + length
            guard offset + totalChunkLen <= bytes.count else {
                throw WorkbenchError.unsupportedFormat("Truncated PNG chunk at offset \(offset)")
            }
            let typeBytes = Array(bytes[(offset + 4)..<(offset + 8)])
            if !inserted && typeBytes == [0x49, 0x45, 0x4E, 0x44] { // "IEND"
                output.append(contentsOf: textChunk)
                inserted = true
            }
            output.append(contentsOf: bytes[offset..<(offset + totalChunkLen)])
            offset += totalChunkLen
        }

        if !inserted {
            output.append(contentsOf: textChunk)
        }
        if offset < bytes.count {
            output.append(contentsOf: bytes[offset..<bytes.count])
        }
        return output
    }

    private static func buildPNGChunk(type: [UInt8], payload: [UInt8]) -> [UInt8] {
        var chunk: [UInt8] = []
        chunk.reserveCapacity(12 + payload.count)
        appendUInt32BE(UInt32(payload.count), to: &chunk)
        chunk.append(contentsOf: type)
        chunk.append(contentsOf: payload)

        var crcInput = [UInt8]()
        crcInput.reserveCapacity(4 + payload.count)
        crcInput.append(contentsOf: type)
        crcInput.append(contentsOf: payload)
        let crc = ieeeCRC32(crcInput)
        appendUInt32BE(crc, to: &chunk)
        return chunk
    }

    public static func ieeeCRC32(_ bytes: [UInt8]) -> UInt32 {
        let initial = zlib.crc32(0, nil, 0)
        let result = bytes.withUnsafeBufferPointer { buf -> uLong in
            guard let base = buf.baseAddress else { return initial }
            return zlib.crc32(initial, base, uInt(buf.count))
        }
        return UInt32(truncatingIfNeeded: result)
    }

    private static func insertJPEGCommentSegment(data: Data, comment: String) throws -> Data {
        let bytes = [UInt8](data)
        guard bytes.count >= 4 && bytes[0] == 0xFF && bytes[1] == 0xD8 else {
            throw WorkbenchError.unsupportedFormat("Invalid JPEG SOI")
        }

        let payload = Array(comment.utf8.prefix(65530))
        let segLen = UInt16(payload.count + 2)
        var comSegment: [UInt8] = [0xFF, 0xFE, UInt8(segLen >> 8), UInt8(segLen & 0xFF)]
        comSegment.append(contentsOf: payload)

        var eoiOffset: Int?
        var pos = 2
        while pos + 1 < bytes.count {
            if bytes[pos] != 0xFF {
                pos += 1
                continue
            }
            while pos + 1 < bytes.count && bytes[pos + 1] == 0xFF {
                pos += 1
            }
            guard pos + 1 < bytes.count else { break }
            let marker = bytes[pos + 1]
            if marker == 0xD9 { // EOI
                eoiOffset = pos
                break
            }
            if marker == 0x00 || marker == 0x01 || (marker >= 0xD0 && marker <= 0xD8) {
                pos += 2
                continue
            }
            if marker == 0xDA { // SOS: scan until unstuffed FF D9
                var scan = pos + 2
                if scan + 1 < bytes.count {
                    let sosLen = (Int(bytes[scan]) << 8) | Int(bytes[scan + 1])
                    scan += sosLen
                }
                while scan + 1 < bytes.count {
                    if bytes[scan] == 0xFF {
                        let next = bytes[scan + 1]
                        if next == 0xD9 {
                            eoiOffset = scan
                            break
                        } else if next == 0x00 || (next >= 0xD0 && next <= 0xD7) || next == 0xFF {
                            scan += 2
                            continue
                        }
                    }
                    scan += 1
                }
                break
            }
            guard pos + 3 < bytes.count else { break }
            let segSize = (Int(bytes[pos + 2]) << 8) | Int(bytes[pos + 3])
            guard segSize >= 2 else { break }
            pos += 2 + segSize
        }

        let insertAt: Int
        if let eoiOffset {
            insertAt = eoiOffset
        } else if bytes.count >= 2 && bytes[bytes.count - 2] == 0xFF && bytes[bytes.count - 1] == 0xD9 {
            insertAt = bytes.count - 2
        } else {
            insertAt = bytes.count
        }

        var out = Data()
        out.reserveCapacity(bytes.count + comSegment.count)
        out.append(contentsOf: bytes[0..<insertAt])
        out.append(contentsOf: comSegment)
        out.append(contentsOf: bytes[insertAt..<bytes.count])
        return out
    }

    private static func insertGIFCommentExtension(data: Data, comment: String) throws -> Data {
        let bytes = [UInt8](data)
        guard bytes.count >= 14 && isGIF(data) else {
            throw WorkbenchError.unsupportedFormat("Invalid GIF header")
        }

        let commentBytes = Array(comment.utf8.prefix(255))
        var commentExt: [UInt8] = [0x21, 0xFE, UInt8(commentBytes.count)]
        commentExt.append(contentsOf: commentBytes)
        commentExt.append(0x00)

        // Walk GIF blocks to find trailer 0x3B cleanly.
        var pos = 6
        let packed = bytes[10]
        pos += 7 // Logical Screen Descriptor
        if (packed & 0x80) != 0 {
            let gctSize = 3 * (1 << (Int(packed & 0x07) + 1))
            pos += gctSize
        }

        var trailerPos: Int?
        while pos < bytes.count {
            let introducer = bytes[pos]
            if introducer == 0x3B {
                trailerPos = pos
                break
            } else if introducer == 0x21 {
                pos += 2 // 0x21 + label
                while pos < bytes.count {
                    let subLen = Int(bytes[pos])
                    pos += 1
                    if subLen == 0 { break }
                    pos += subLen
                }
            } else if introducer == 0x2C {
                guard pos + 10 <= bytes.count else { break }
                let imgPacked = bytes[pos + 9]
                pos += 10
                if (imgPacked & 0x80) != 0 {
                    let lctSize = 3 * (1 << (Int(imgPacked & 0x07) + 1))
                    pos += lctSize
                }
                guard pos < bytes.count else { break }
                pos += 1 // LZW minimum code size
                while pos < bytes.count {
                    let subLen = Int(bytes[pos])
                    pos += 1
                    if subLen == 0 { break }
                    pos += subLen
                }
            } else {
                break
            }
        }

        if let trailerPos {
            var out = Data()
            out.reserveCapacity(bytes.count + commentExt.count)
            out.append(contentsOf: bytes[0..<trailerPos])
            out.append(contentsOf: commentExt)
            out.append(contentsOf: bytes[trailerPos..<bytes.count])
            return out
        }

        // Fallback: if ends with 0x3B, append trailing 0x00 after 0x3B; else append commentExt + 0x3B.
        var out = data
        if bytes.last == 0x3B {
            out.append(0x00)
        } else {
            out.append(contentsOf: commentExt)
            out.append(0x3B)
        }
        return out
    }

    // MARK: - LSB Watermark (via ImageIO + CoreGraphics)

    private static func lsbChannelOffsets(in pixels: [UInt8]) -> [Int] {
        var opaqueOffsets: [Int] = []
        var nonZeroAlphaOffsets: [Int] = []
        let pixelCount = pixels.count / 4
        for pixelIdx in 0..<pixelCount {
            let base = pixelIdx * 4
            let alpha = pixels[base + 3]
            if alpha == 255 {
                opaqueOffsets.append(base)
                opaqueOffsets.append(base + 1)
                opaqueOffsets.append(base + 2)
            }
            if alpha >= 2 {
                nonZeroAlphaOffsets.append(base)
                nonZeroAlphaOffsets.append(base + 1)
                nonZeroAlphaOffsets.append(base + 2)
            }
        }
        if opaqueOffsets.count >= 40 {
            return opaqueOffsets
        }
        return nonZeroAlphaOffsets
    }

    private static func mutateLSBWatermark(data: Data, watermark: String) throws -> Data {
        if isAnimatedImage(data: data) {
            return data
        }
        if isWebP(data) {
            return try insertWebPMetadataChunk(data: data, comment: watermark)
        }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let sourceUTI = CGImageSourceGetType(source) as String? else {
            throw WorkbenchError.unsupportedFormat("Unable to decode image via ImageIO for LSB watermark")
        }
        guard let decoded = decodeRGBA(data: data) else {
            throw WorkbenchError.unsupportedFormat("Unable to decode RGBA pixels for LSB watermark")
        }

        let width = decoded.width
        let height = decoded.height
        var pixels = decoded.pixels

        // Capacity in bits across opaque (or non-transparent) RGB channels, preserving alpha untouched.
        let channelOffsets = lsbChannelOffsets(in: pixels)
        let maxPayloadBytes = (channelOffsets.count - 32) / 8
        guard maxPayloadBytes >= 1 else {
            return data
        }

        let rawUTF8 = Array(watermark.utf8.prefix(maxPayloadBytes))
        let len = UInt32(rawUTF8.count)
        var messageBytes: [UInt8] = [
            UInt8((len >> 24) & 0xFF),
            UInt8((len >> 16) & 0xFF),
            UInt8((len >> 8) & 0xFF),
            UInt8(len & 0xFF)
        ]
        messageBytes.append(contentsOf: rawUTF8)

        let totalBits = messageBytes.count * 8
        for bitIndex in 0..<totalBits {
            let bytePos = bitIndex / 8
            let bitInByte = 7 - (bitIndex % 8)
            let bit = (messageBytes[bytePos] >> bitInByte) & 1

            let offset = channelOffsets[bitIndex]
            let pixelBase = (offset / 4) * 4
            let alpha = pixels[pixelBase + 3]
            var val = (pixels[offset] & 0xFE) | bit
            if val > alpha {
                // Step down by 2 so both `val <= alpha` and `(val & 1) == bit` hold.
                val = val >= 2 ? val - 2 : alpha
            }
            pixels[offset] = val
        }

        return try encodeRGBA(
            pixels: pixels,
            width: width,
            height: height,
            destinationUTI: targetEncodingUTI(from: sourceUTI)
        )
    }

    public static func extractLSBWatermark(data: Data) -> String? {
        guard let decoded = decodeRGBA(data: data) else { return nil }
        let pixels = decoded.pixels
        let channelOffsets = lsbChannelOffsets(in: pixels)
        let totalBits = channelOffsets.count
        guard totalBits >= 40 else { return nil }

        func readBit(at index: Int) -> UInt8 {
            pixels[channelOffsets[index]] & 1
        }

        var len: UInt32 = 0
        for i in 0..<32 {
            len = (len << 1) | UInt32(readBit(at: i))
        }
        let byteCount = Int(len)
        guard byteCount > 0, (32 + byteCount * 8) <= totalBits else { return nil }

        var payload = [UInt8](repeating: 0, count: byteCount)
        for b in 0..<byteCount {
            var byteVal: UInt8 = 0
            for bit in 0..<8 {
                byteVal = (byteVal << 1) | readBit(at: 32 + b * 8 + bit)
            }
            payload[b] = byteVal
        }
        return String(bytes: payload, encoding: .utf8)
    }

    // MARK: - Pixel Perturbation (via ImageIO + CoreGraphics)

    private static func mutatePixelPerturbation(data: Data, seed: String, stdDev: Double) throws -> Data {
        if isAnimatedImage(data: data) {
            return data
        }
        if isWebP(data) {
            // Preserve WebP container format cleanly when ImageIO WebP encoder is unavailable.
            let supported = (CGImageDestinationCopyTypeIdentifiers() as? [String]) ?? []
            if !supported.contains("org.webmproject.webp") {
                return try insertWebPMetadataChunk(data: data, comment: "obf:px:\(shortSeedTag(seed))")
            }
        }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let sourceUTI = CGImageSourceGetType(source) as String? else {
            throw WorkbenchError.unsupportedFormat("Unable to decode image via ImageIO for pixel perturbation")
        }
        guard let decoded = decodeRGBA(data: data) else {
            throw WorkbenchError.unsupportedFormat("Unable to decode RGBA pixels for pixel perturbation")
        }

        let width = decoded.width
        let height = decoded.height
        var pixels = decoded.pixels
        let maxDelta = max(1, Int(abs(stdDev).rounded()))
        var prng = SeededPRNG(seed: "\(seed)::pixel-perturb")
        var anyModified = false

        for pixelIdx in 0..<(width * height) {
            let base = pixelIdx * 4
            let alpha = pixels[base + 3]
            if alpha == 0 {
                continue // Keep alpha == 0 pixels untouched
            }
            let maxChannel = Int(alpha)
            for c in 0..<3 {
                let delta = prng.nextInt(upperBound: maxDelta * 2 + 1) - maxDelta
                let orig = Int(pixels[base + c])
                var perturbed = min(maxChannel, max(0, orig + delta))
                if !anyModified && perturbed == orig && maxChannel > 0 {
                    perturbed = orig > 0 ? orig - 1 : min(maxChannel, orig + 1)
                }
                if perturbed != orig {
                    anyModified = true
                }
                pixels[base + c] = UInt8(perturbed)
            }
        }

        return try encodeRGBA(
            pixels: pixels,
            width: width,
            height: height,
            destinationUTI: targetEncodingUTI(from: sourceUTI)
        )
    }

    // MARK: - CoreGraphics / ImageIO Encoding

    private static func targetEncodingUTI(from sourceUTI: String) -> CFString {
        if sourceUTI == UTType.jpeg.identifier || sourceUTI == "public.jpeg" {
            return UTType.jpeg.identifier as CFString
        }
        return UTType.png.identifier as CFString
    }

    private static func encodeRGBA(
        pixels: [UInt8],
        width: Int,
        height: Int,
        destinationUTI: CFString
    ) throws -> Data {
        var mutablePixels = pixels
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue

        let cgImage: CGImage? = mutablePixels.withUnsafeMutableBytes { rawPtr in
            guard let base = rawPtr.baseAddress,
                  let ctx = CGContext(
                    data: base,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: width * 4,
                    space: colorSpace,
                    bitmapInfo: bitmapInfo
                  ) else {
                return nil
            }
            return ctx.makeImage()
        }
        guard let cgImage else {
            throw WorkbenchError.unsupportedFormat("Failed to synthesize CGImage after pixel mutation")
        }

        let output = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(output, destinationUTI, 1, nil) else {
            throw WorkbenchError.unsupportedFormat("Failed to create CGImageDestination for \(destinationUTI)")
        }
        CGImageDestinationAddImage(dest, cgImage, nil)
        guard CGImageDestinationFinalize(dest) else {
            throw WorkbenchError.unsupportedFormat("CGImageDestinationFinalize failed")
        }
        return output as Data
    }

    // MARK: - Byte Helpers

    private static func readUInt32BE(_ bytes: [UInt8], at offset: Int) -> UInt32 {
        (UInt32(bytes[offset]) << 24) |
        (UInt32(bytes[offset + 1]) << 16) |
        (UInt32(bytes[offset + 2]) << 8) |
        UInt32(bytes[offset + 3])
    }

    private static func appendUInt32BE(_ value: UInt32, to array: inout [UInt8]) {
        array.append(UInt8((value >> 24) & 0xFF))
        array.append(UInt8((value >> 16) & 0xFF))
        array.append(UInt8((value >> 8) & 0xFF))
        array.append(UInt8(value & 0xFF))
    }

    private static func shortSeedTag(_ seed: String) -> String {
        let digest = SHA256.hash(data: Data(seed.utf8))
        return digest.prefix(6).map { String(format: "%02x", $0) }.joined()
    }
}
