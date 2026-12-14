import CryptoKit
import Foundation
import WorkbenchModels

/// Format-compliant audio & video container hash mutator.
/// Mutates file SHA-256 deterministically using standard padding/free chunks without altering
/// decoded audio/video samples or breaking AVFoundation / CoreAudio playback:
/// - WAV (`RIFF....WAVE`): appends a standard RIFF `JUNK` chunk and updates the RIFF size header.
/// - CAF (`caff`): appends a standard Core Audio Format `free` chunk (4-byte type + 8-byte BE size).
/// - MP4 / M4A / MOV (ISO BMFF): appends a standard top-level `free` atom (4-byte BE size + `"free"`).
/// - MP3: appends a standard ID3v1-free/APE-safe trailing comment or pads an existing ID3v2 tag.
public enum MediaMutator: Sendable {
    public static let supportedExtensions: Set<String> = ["wav", "caf", "mp4", "m4a", "mov", "mp3"]

    @discardableResult
    public static func mutateFile(at url: URL, seed: String) throws -> Bool {
        let ext = url.pathExtension.lowercased()
        guard supportedExtensions.contains(ext) else { return false }
        let original = try Data(contentsOf: url)
        guard !original.isEmpty else { return false }

        let mutated: Data
        switch ext {
        case "wav":
            mutated = try mutateWAV(original, seed: seed)
        case "caf":
            mutated = try mutateCAF(original, seed: seed)
        case "mp4", "m4a", "mov":
            mutated = try mutateISOBMFF(original, seed: seed)
        case "mp3":
            mutated = try mutateMP3(original, seed: seed)
        default:
            return false
        }

        guard mutated != original else { return false }
        try mutated.write(to: url, options: [.atomic])
        return true
    }

    // MARK: - WAV (RIFF / WAVE -> JUNK chunk)

    public static func mutateWAV(_ data: Data, seed: String) throws -> Data {
        guard data.count >= 12 else {
            throw WorkbenchError.unsupportedFormat("WAV file too small (\(data.count) bytes)")
        }
        let riffMagic = Array(data.prefix(4))
        let waveMagic = Array(data[8..<12])
        guard riffMagic == Array("RIFF".utf8), waveMagic == Array("WAVE".utf8) else {
            throw WorkbenchError.unsupportedFormat("Invalid WAV RIFF/WAVE header")
        }

        let payload = deterministicTagBytes(seed: seed, prefix: "OBFW", length: 16)
        var out = data
        // RIFF chunks must start on an even byte offset
        if out.count % 2 != 0 {
            out.append(0x00)
        }
        out.append(contentsOf: Array("JUNK".utf8))
        var chunkSizeLE = UInt32(payload.count).littleEndian
        withUnsafeBytes(of: &chunkSizeLE) { out.append(contentsOf: $0) }
        out.append(contentsOf: payload)

        // Update RIFF total chunk size (total file size - 8)
        let newRiffSize = UInt32(clamping: out.count - 8)
        var riffSizeLE = newRiffSize.littleEndian
        withUnsafeBytes(of: &riffSizeLE) { bytes in
            out.replaceSubrange(4..<8, with: bytes)
        }
        return out
    }

    // MARK: - CAF (Core Audio Format -> free chunk)

    public static func mutateCAF(_ data: Data, seed: String) throws -> Data {
        guard data.count >= 8 else {
            throw WorkbenchError.unsupportedFormat("CAF file too small (\(data.count) bytes)")
        }
        let magic = Array(data.prefix(4))
        guard magic == Array("caff".utf8) else {
            throw WorkbenchError.unsupportedFormat("Invalid CAF header")
        }

        // CAF chunk header: 4-byte mChunkType ("free") + 8-byte Int64 BE mChunkSize
        let payload = deterministicTagBytes(seed: seed, prefix: "OBFC", length: 16)
        var out = data

        // Walk existing chunks starting after the 8-byte CAFFileHeader (`caff` + version + flags).
        // Per Apple CAF spec, a trailing `data` chunk may set mChunkSize = -1 meaning "extends to EOF".
        // Finalize that chunk's explicit byte size before appending a `free` chunk so the `free` bytes
        // are not interpreted as audio samples.
        var offset = 8
        while offset + 12 <= out.count {
            var rawSizeBE: Int64 = 0
            _ = withUnsafeMutableBytes(of: &rawSizeBE) { dst in
                out.copyBytes(to: dst, from: (offset + 4)..<(offset + 12))
            }
            let chunkSize = Int64(bigEndian: rawSizeBE)
            let chunkDataStart = offset + 12
            if chunkSize == -1 {
                let actualSize = Int64(out.count - chunkDataStart)
                var fixedSizeBE = actualSize.bigEndian
                withUnsafeBytes(of: &fixedSizeBE) { bytes in
                    out.replaceSubrange((offset + 4)..<(offset + 12), with: bytes)
                }
                break
            }
            guard chunkSize >= 0 else { break }
            let nextOffset = chunkDataStart + Int(chunkSize)
            if nextOffset <= offset || nextOffset > out.count {
                break
            }
            offset = nextOffset
        }

        out.append(contentsOf: Array("free".utf8))
        var sizeBE = Int64(payload.count).bigEndian
        withUnsafeBytes(of: &sizeBE) { out.append(contentsOf: $0) }
        out.append(contentsOf: payload)
        return out
    }

    // MARK: - MP4 / M4A / MOV (ISO BMFF -> free atom)

    public static func mutateISOBMFF(_ data: Data, seed: String) throws -> Data {
        guard data.count >= 8 else {
            throw WorkbenchError.unsupportedFormat("ISO BMFF container too small (\(data.count) bytes)")
        }
        let ftyp = Array(data[4..<8])
        let validTopAtoms: Set<[UInt8]> = [
            Array("ftyp".utf8),
            Array("moov".utf8),
            Array("mdat".utf8),
            Array("free".utf8),
            Array("wide".utf8)
        ]
        guard validTopAtoms.contains(ftyp) else {
            throw WorkbenchError.unsupportedFormat("Invalid ISO BMFF container header")
        }

        let payload = deterministicTagBytes(seed: seed, prefix: "OBFM", length: 16)
        let atomSize = UInt32(8 + payload.count)
        var out = data
        var sizeBE = atomSize.bigEndian
        withUnsafeBytes(of: &sizeBE) { out.append(contentsOf: $0) }
        out.append(contentsOf: Array("free".utf8))
        out.append(contentsOf: payload)
        return out
    }

    // MARK: - MP3 (ID3v2 padding or ID3v1-compatible trailer)

    public static func mutateMP3(_ data: Data, seed: String) throws -> Data {
        guard data.count >= 4 else {
            throw WorkbenchError.unsupportedFormat("MP3 file too small (\(data.count) bytes)")
        }
        let payload = deterministicTagBytes(seed: seed, prefix: "OBF3", length: 16)

        // If the MP3 starts with an ID3v2 header ("ID3"), insert a version-appropriate metadata frame
        // at the end of the ID3v2 tag body and update the synchsafe tag size (and v2.4 footer if present).
        if data.count >= 10, Array(data.prefix(3)) == Array("ID3".utf8) {
            let majorVersion = data[3]
            let headerFlags = data[5]
            let b6 = Int(data[6] & 0x7F)
            let b7 = Int(data[7] & 0x7F)
            let b8 = Int(data[8] & 0x7F)
            let b9 = Int(data[9] & 0x7F)
            let existingTagSize = (b6 << 21) | (b7 << 14) | (b8 << 7) | b9
            let tagBodyEnd = 10 + existingTagSize
            let hasFooter = (majorVersion == 4) && ((headerFlags & 0x10) != 0)
            let totalTagEnd = tagBodyEnd + (hasFooter ? 10 : 0)

            if totalTagEnd <= data.count {
                var frame = Data()
                if majorVersion == 2 {
                    // ID3v2.2 uses 3-byte frame IDs ("TXX") and 3-byte big-endian frame sizes, no frame flags.
                    var framePayload = Data([0x00]) // ISO-8859-1 text encoding
                    framePayload.append(contentsOf: Array("obf\0".utf8))
                    framePayload.append(contentsOf: payload)
                    let fSize = framePayload.count
                    frame.append(contentsOf: Array("TXX".utf8))
                    frame.append(UInt8((fSize >> 16) & 0xFF))
                    frame.append(UInt8((fSize >> 8) & 0xFF))
                    frame.append(UInt8(fSize & 0xFF))
                    frame.append(framePayload)
                } else {
                    // ID3v2.3 / ID3v2.4 PRIV frame: "PRIV" (4) + size (4) + flags (2) + owner\0 + payload
                    let ownerBytes = Array("obf.meta\0".utf8)
                    let framePayload = ownerBytes + payload
                    frame.append(contentsOf: Array("PRIV".utf8))
                    if majorVersion == 4 {
                        // ID3v2.4 frame size is a 28-bit synchsafe integer
                        let fSize = framePayload.count
                        frame.append(UInt8((fSize >> 21) & 0x7F))
                        frame.append(UInt8((fSize >> 14) & 0x7F))
                        frame.append(UInt8((fSize >> 7) & 0x7F))
                        frame.append(UInt8(fSize & 0x7F))
                    } else {
                        var frameSizeBE = UInt32(framePayload.count).bigEndian
                        withUnsafeBytes(of: &frameSizeBE) { frame.append(contentsOf: $0) }
                    }
                    frame.append(contentsOf: [0x00, 0x00])
                    frame.append(contentsOf: framePayload)
                }

                let newTagSize = existingTagSize + frame.count
                let synchsafeSize: [UInt8] = [
                    UInt8((newTagSize >> 21) & 0x7F),
                    UInt8((newTagSize >> 14) & 0x7F),
                    UInt8((newTagSize >> 7) & 0x7F),
                    UInt8(newTagSize & 0x7F)
                ]
                var out = Data()
                out.append(contentsOf: data[0..<6])
                out.append(contentsOf: synchsafeSize)
                out.append(contentsOf: data[10..<tagBodyEnd])
                out.append(frame)
                if hasFooter {
                    // Preserve the 10-byte ID3v2.4 footer ("3DI" + ver + flags) and update its size field
                    out.append(contentsOf: data[tagBodyEnd..<(tagBodyEnd + 6)])
                    out.append(contentsOf: synchsafeSize)
                    out.append(contentsOf: data[totalTagEnd...])
                } else {
                    out.append(contentsOf: data[tagBodyEnd...])
                }
                return out
            }
        }

        // Otherwise, prepend a minimal valid ID3v2.3 header with a PRIV frame so MPEG frames remain untouched.
        let ownerBytes = Array("obf.meta\0".utf8)
        let framePayload = ownerBytes + payload
        var frame = Data()
        frame.append(contentsOf: Array("PRIV".utf8))
        var frameSizeBE = UInt32(framePayload.count).bigEndian
        withUnsafeBytes(of: &frameSizeBE) { frame.append(contentsOf: $0) }
        frame.append(contentsOf: [0x00, 0x00])
        frame.append(contentsOf: framePayload)

        let tagSize = frame.count
        var out = Data()
        out.append(contentsOf: Array("ID3".utf8))
        out.append(contentsOf: [0x03, 0x00, 0x00]) // ID3v2.3.0, flags = 0
        out.append(UInt8((tagSize >> 21) & 0x7F))
        out.append(UInt8((tagSize >> 14) & 0x7F))
        out.append(UInt8((tagSize >> 7) & 0x7F))
        out.append(UInt8(tagSize & 0x7F))
        out.append(frame)
        out.append(data)
        return out
    }

    // MARK: - Helpers

    private static func deterministicTagBytes(seed: String, prefix: String, length: Int) -> [UInt8] {
        let digest = SHA256.hash(data: Data("media-mutate::\(seed)".utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        let combined = "\(prefix)-\(hex)"
        let utf8 = Array(combined.utf8)
        if utf8.count >= length {
            return Array(utf8.prefix(length))
        }
        return utf8 + Array(repeating: 0x20, count: length - utf8.count)
    }
}
