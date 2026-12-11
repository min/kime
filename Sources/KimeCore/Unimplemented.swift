/// Marks a body that a spec pass declared but an impl pass has not filled in yet.
///
/// `grep -rn "unimplemented()" Sources/` is the remaining-work list; the final
/// audit requires it to be empty.
package func unimplemented(
    _ function: StaticString = #function,
    file: StaticString = #fileID,
    line: UInt = #line
) -> Never {
    fatalError("unimplemented: \(function)", file: file, line: line)
}
