
struct OrchardCrate {
    let pearCount: Int

    func displayTally() -> String {
        return String(pearCount)
    }
}

final class OrchardBin {
    private let crate = OrchardCrate(pearCount: 3)

    func describeBin() -> String {
        return crate.displayTally()
    }
}
