/// What a piece of source code is, for colouring it.
public enum CodeTokenKind: String, Sendable, Hashable, CaseIterable {
    case keyword
    case string
    case number
    case comment
    /// A type name.
    case type
    /// A function or method name, where it is declared or called.
    case function
    /// A property, field or object key.
    case property
    /// A variable or parameter the language marks as such (`$name`, `@name`).
    case variable
    /// `true`, `false`, `nil`, `null`, `None` and other built-in constants.
    case constant
    /// An attribute, annotation, decorator or preprocessor directive.
    case attribute
    /// A markup tag name.
    case tag
    case `operator`
    case punctuation
    /// A line a diff adds.
    case inserted
    /// A line a diff removes.
    case deleted
}
