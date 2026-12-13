#if canImport(AppKitBackend)
import AppKit
import iPodKit

final class DeviceNameFormatter: Formatter {
    var rules: DeviceNameInputRules = .general
    var rejected: () -> Void = { NSSound.beep() }
    override func string(for obj: Any?) -> String? { obj as? String }
    override func getObjectValue(_ obj: AutoreleasingUnsafeMutablePointer<AnyObject?>?, for string: String,
                                 errorDescription error: AutoreleasingUnsafeMutablePointer<NSString?>?) -> Bool {
        obj?.pointee = string as NSString
        return true
    }
    override func isPartialStringValid(_ partialStringPtr: AutoreleasingUnsafeMutablePointer<NSString>,
        proposedSelectedRange proposedSelRangePtr: NSRangePointer?, originalString origString: String,
        originalSelectedRange origSelRange: NSRange, errorDescription error: AutoreleasingUnsafeMutablePointer<NSString?>?) -> Bool {
        let candidate = partialStringPtr.pointee as String
        if candidate == origString || rules.acceptsPartial(candidate) { return true }
        if !rules.acceptsPartial(origString), candidate.utf8.count < origString.utf8.count {
            var original = origString.utf8.makeIterator()
            let deletingOnly = candidate.utf8.allSatisfy { byte in
                while let next = original.next() { if next == byte { return true } }
                return false
            }
            if deletingOnly { return true }
        }
        rejected()
        return false
    }
}
#endif
