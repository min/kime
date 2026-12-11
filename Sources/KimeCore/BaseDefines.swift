/// Assigns `newValue` to `value` if they differ; returns whether it assigned
/// (`ASCompareAssign` / `ASCompareAssignObjects` / `ASCompareAssignCopy`).
///
/// Node property setters use this under the instance lock to skip work when nothing changed.
@discardableResult package func compareAssign<T: Equatable>(_ value: inout T, _ newValue: T) -> Bool {
    compareAssign(&value, newValue, by: ==)
}

/// ``compareAssign(_:_:)`` with a custom equality (`ASCompareAssignCustom`).
@discardableResult package func compareAssign<T>(_ value: inout T, _ newValue: T, by isEqual: (T, T) -> Bool) -> Bool {
    if isEqual(value, newValue) {
        return false
    }
    value = newValue
    return true
}
