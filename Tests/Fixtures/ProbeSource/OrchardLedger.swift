import Foundation

@objc(OrchardLedger)
public final class OrchardLedger: NSObject {
    @objc public func tallyOrchard(_ count: Int) -> String {
        return "Total " + String(count)
    }
}
