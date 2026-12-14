import XCTest
@testable import ProfileStore

final class ProfileStoreTests_SeededPRNG: XCTestCase {
    func testIdenticalSeedProducesIdenticalSequence() {
        var rng1 = SeededPRNG(seed: "orchard-seed-alpha")
        var rng2 = SeededPRNG(seed: "orchard-seed-alpha")

        let seq1 = (0..<50).map { _ in rng1.next() }
        let seq2 = (0..<50).map { _ in rng2.next() }
        XCTAssertEqual(seq1, seq2)

        let ints1 = (0..<30).map { _ in rng1.nextInt(upperBound: 1000) }
        let ints2 = (0..<30).map { _ in rng2.nextInt(upperBound: 1000) }
        XCTAssertEqual(ints1, ints2)

        let items = Array(0..<20)
        XCTAssertEqual(rng1.shuffled(items), rng2.shuffled(items))
    }

    func testDistinctSeedsProduceDistinctStreams() {
        var rngA = SeededPRNG(seed: "variant-A")
        var rngB = SeededPRNG(seed: "variant-B")

        let seqA = (0..<20).map { _ in rngA.next() }
        let seqB = (0..<20).map { _ in rngB.next() }
        XCTAssertNotEqual(seqA, seqB)

        let setA = Set(seqA)
        let setB = Set(seqB)
        XCTAssertTrue(setA.isDisjoint(with: setB))
    }

    func testSubstreamAndRanges() {
        let root = SeededPRNG(seed: "main-seed")
        var sub1a = root.deriveSubstream(label: "swift")
        var sub1b = root.deriveSubstream(label: "swift")
        var sub2 = root.deriveSubstream(label: "objc")

        XCTAssertEqual((0..<10).map { _ in sub1a.next() }, (0..<10).map { _ in sub1b.next() })
        XCTAssertNotEqual((0..<10).map { _ in sub1a.next() }, (0..<10).map { _ in sub2.next() })

        for _ in 0..<200 {
            let val = sub1a.nextInt(upperBound: 7)
            XCTAssertGreaterThanOrEqual(val, 0)
            XCTAssertLessThan(val, 7)

            let dbl = sub1a.nextDouble()
            XCTAssertGreaterThanOrEqual(dbl, 0.0)
            XCTAssertLessThan(dbl, 1.0)
        }
    }
}
