import Foundation

/// Per-section information supplied by the data source.
public protocol SectionContext: AnyObject, Sendable {
    /// Custom name of this section, for debugging only.
    var sectionName: String? { get }
}

/// The metadata of one section, independent of its contents.
///
/// `sectionID` is namespaced to the data controller that created the section and identifies the section
/// across updates; equality and hashing use it alone.
@usableFromInline package struct Section: Sendable, Hashable {
    package let sectionID: Int
    package let context: (any SectionContext)?

    package init(sectionID: Int, context: (any SectionContext)? = nil) {
        self.sectionID = sectionID
        self.context = context
    }

    @usableFromInline package static func == (lhs: Section, rhs: Section) -> Bool {
        lhs.sectionID == rhs.sectionID
    }

    @usableFromInline package func hash(into hasher: inout Hasher) {
        hasher.combine(sectionID)
    }
}
