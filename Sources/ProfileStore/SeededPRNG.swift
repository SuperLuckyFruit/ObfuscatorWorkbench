import CryptoKit
import Foundation

/// Deterministic 64-bit PRNG backed by SHA-256 -> SplitMix64 -> Xoshiro256++.
public struct SeededPRNG: RandomNumberGenerator, Sendable, Equatable, Hashable {
    public let seedString: String
    private var s0: UInt64
    private var s1: UInt64
    private var s2: UInt64
    private var s3: UInt64

    public init(seed: String) {
        self.seedString = seed
        let digest = Array(SHA256.hash(data: Data(seed.utf8)))
        var sm0 = Self.splitMix64(Self.loadUInt64LE(digest, offset: 0))
        var sm1 = Self.splitMix64(Self.loadUInt64LE(digest, offset: 8))
        var sm2 = Self.splitMix64(Self.loadUInt64LE(digest, offset: 16))
        var sm3 = Self.splitMix64(Self.loadUInt64LE(digest, offset: 24))

        // Chain SplitMix64 one extra step across lanes so even degenerate hashes diffuse across all 256 state bits.
        sm0 = Self.splitMix64(sm0 ^ 0x9E3779B97F4A7C15)
        sm1 = Self.splitMix64(sm1 ^ sm0)
        sm2 = Self.splitMix64(sm2 ^ sm1)
        sm3 = Self.splitMix64(sm3 ^ sm2)

        if (sm0 | sm1 | sm2 | sm3) == 0 {
            sm0 = 0x9E3779B97F4A7C15
        }
        self.s0 = sm0
        self.s1 = sm1
        self.s2 = sm2
        self.s3 = sm3
    }

    public mutating func next() -> UInt64 {
        let result = Self.rotl(s0 &+ s3, 23) &+ s0
        let t = s1 << 17

        s2 ^= s0
        s3 ^= s1
        s1 ^= s2
        s0 ^= s3
        s2 ^= t
        s3 = Self.rotl(s3, 45)

        return result
    }

    public mutating func nextInt(upperBound: Int) -> Int {
        precondition(upperBound > 0, "upperBound must be positive")
        return Int(next(upperBound: UInt64(upperBound)))
    }

    public mutating func nextDouble() -> Double {
        let value = next() >> 11
        return Double(value) / Double(1 << 53)
    }

    public mutating func pick<T>(from elements: [T]) -> T? {
        guard !elements.isEmpty else { return nil }
        let idx = nextInt(upperBound: elements.count)
        return elements[idx]
    }

    public mutating func shuffled<T>(_ elements: [T]) -> [T] {
        var copy = elements
        guard copy.count > 1 else { return copy }
        for i in stride(from: copy.count - 1, through: 1, by: -1) {
            let j = nextInt(upperBound: i + 1)
            if i != j {
                copy.swapAt(i, j)
            }
        }
        return copy
    }

    public func deriveSubstream(label: String) -> SeededPRNG {
        SeededPRNG(seed: "\(seedString)::\(label)")
    }

    private static func splitMix64(_ value: UInt64) -> UInt64 {
        var z = value &+ 0x9E3779B97F4A7C15
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }

    private static func loadUInt64LE(_ bytes: [UInt8], offset: Int) -> UInt64 {
        var value: UInt64 = 0
        for i in 0..<8 {
            value |= UInt64(bytes[offset + i]) << (i * 8)
        }
        return value
    }

    private static func rotl(_ x: UInt64, _ k: Int) -> UInt64 {
        (x << k) | (x >> (64 - k))
    }
}
