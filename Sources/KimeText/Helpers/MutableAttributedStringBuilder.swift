import Foundation

// The builder owns the mutable string it is composing.

/// Composes an attributed string, coalescing attribute changes into as few edits as possible.
///
/// Group calls for the same range together, and avoid alternating between `addAttribute` and
/// `setAttributes` (each switch commits the pending changes). Use once: after
/// `composedAttributedString()` further edits modify the returned string.
public final class MutableAttributedStringBuilder {
    /// One pending attribute transaction: attributes to add (or set) over a single range.
    private struct Pending {
        var range: NSRange
        var isSet: Bool
        var attributes: [NSAttributedString.Key: Any]
    }

    /// The string being composed (pending attributes not yet applied).
    private let string: NSMutableAttributedString
    /// The transaction being accumulated, committed when the range or kind changes.
    private var pending: Pending?

    public init(string: String, attributes: [NSAttributedString.Key: Any]? = nil) {
        self.string = NSMutableAttributedString(string: string, attributes: attributes)
    }

    public init(attributedString: NSAttributedString) {
        string = NSMutableAttributedString(attributedString: attributedString)
    }

    /// The length in UTF-16 code units.
    public var length: Int {
        string.length
    }

    public func replaceCharacters(range: NSRange, string: String) {
        applyPendingAttributes()
        self.string.replaceCharacters(in: range, with: string)
    }

    public func set(attributes: [NSAttributedString.Key: Any]?, range: NSRange) {
        accumulate(attributes ?? [:], range: range, isSet: true)
    }

    public func add(attribute: NSAttributedString.Key, value: Any, range: NSRange) {
        accumulate([attribute: value], range: range, isSet: false)
    }

    public func add(attributes: [NSAttributedString.Key: Any], range: NSRange) {
        accumulate(attributes, range: range, isSet: false)
    }

    public func remove(attribute: NSAttributedString.Key, range: NSRange) {
        // Pending attributes must land first for the removal to apply to them.
        applyPendingAttributes()
        string.removeAttribute(attribute, range: range)
    }

    public func replaceCharacters(range: NSRange, attributedString: NSAttributedString) {
        applyPendingAttributes()
        string.replaceCharacters(in: range, with: attributedString)
    }

    public func insert(attributedString: NSAttributedString, location: Int) {
        applyPendingAttributes()
        string.insert(attributedString, at: location)
    }

    public func append(attributedString: NSAttributedString) {
        applyPendingAttributes()
        string.append(attributedString)
    }

    public func deleteCharacters(range: NSRange) {
        applyPendingAttributes()
        string.deleteCharacters(in: range)
    }

    public func set(attributedString: NSAttributedString) {
        applyPendingAttributes()
        string.setAttributedString(attributedString)
    }

    /// Applies pending changes and returns the composed string (the builder's own instance).
    public func composedAttributedString() -> NSMutableAttributedString {
        applyPendingAttributes()
        return string
    }

    // MARK: Pending attribution

    /// Merges `attributes` into the pending transaction, committing it first when the kind (add or
    /// set) or the range differs.
    private func accumulate(_ attributes: [NSAttributedString.Key: Any], range: NSRange, isSet: Bool) {
        if let current = pending, current.isSet != isSet || current.range != range {
            applyPendingAttributes()
        }
        if pending == nil {
            pending = Pending(range: range, isSet: isSet, attributes: [:])
        }
        pending!.attributes.merge(attributes) { _, new in new }
    }

    private func applyPendingAttributes() {
        guard let current = pending else { return }
        pending = nil
        if current.isSet {
            string.setAttributes(current.attributes, range: current.range)
        } else if !current.attributes.isEmpty {
            string.addAttributes(current.attributes, range: current.range)
        }
    }
}
