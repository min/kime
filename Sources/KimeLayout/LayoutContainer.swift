import CoreGraphics
import KimeCore
import Synchronization

/// Measures and positions children within a proposed size range.
public protocol LayoutContainer: LayoutElement {
    var core: LayoutContainerCore { get }
}

/// The state shared by every layout container, guarded by a mutex.
public final class LayoutContainerCore: Sendable {
    struct State {
        var isMutable = true
        var children: [any LayoutElement] = []
        var traitCollection = TraitCollection.default
        var debugName: String?
    }

    let state = Mutex(State())
    public let style = LayoutStyle()

    public init() {}
}

public extension LayoutContainer {
    var layoutElementType: LayoutElementType {
        .layoutContainer
    }

    var style: LayoutStyle {
        core.style
    }

    var sublayoutElements: [any LayoutElement] {
        children
    }

    var traitCollection: TraitCollection {
        get { core.state.withLock { $0.traitCollection } }
        set { core.state.withLock { $0.traitCollection = newValue } }
    }

    var isMutable: Bool {
        get { core.state.withLock { $0.isMutable } }
        set { core.state.withLock { $0.isMutable = newValue } }
    }

    var child: (any LayoutElement)? {
        get {
            core.state.withLock { state in
                assert(state.children.count < 2, "This layout spec does not support more than one child. Use children.")
                return state.children.first
            }
        }
        set {
            core.state.withLock { state in
                assert(state.isMutable, "Cannot set properties when layout spec is not mutable")
                assert(state.children.count < 2, "This layout spec does not support more than one child. Use children.")
                if let newValue {
                    if state.children.isEmpty {
                        state.children.append(newValue)
                    } else {
                        state.children[0] = newValue
                    }
                } else if !state.children.isEmpty {
                    state.children.removeFirst()
                }
            }
        }
    }

    var children: [any LayoutElement] {
        get { core.state.withLock { $0.children } }
        set {
            core.state.withLock { state in
                assert(state.isMutable, "Cannot set properties when layout spec is not mutable")
                state.children = newValue
            }
        }
    }

    var debugName: String? {
        get { core.state.withLock { $0.debugName } }
        set { core.state.withLock { $0.debugName = newValue } }
    }

    func set(child: (any LayoutElement)?, index: Int) {
        core.state.withLock { state in
            assert(state.isMutable, "Cannot set properties when layout container is not mutable")
            let element: any LayoutElement = child ?? NullLayout.shared
            if child != nil {
                while state.children.count < index {
                    state.children.append(NullLayout.shared)
                }
            }
            if index < state.children.count {
                state.children[index] = element
            } else {
                state.children.append(element)
            }
        }
    }

    func child(index: Int) -> (any LayoutElement)? {
        core.state.withLock { state in
            guard index < state.children.count else { return nil }
            let element = state.children[index]
            assert(!(element is NullLayout), "Access child at index without set a child at that index")
            return element
        }
    }

    var asciiArtString: String {
        LayoutContainerAsciiArt.string(children: children, parentName: asciiArtName)
    }

    var asciiArtName: String {
        let base = String(describing: type(of: self))
        return debugName.map { "\(base) (\($0))" } ?? base
    }

    package func findDuplicatedElementsInSubtree() -> [any LayoutElement]? {
        var workingSet = Set<ObjectIdentifier>()
        var result: [any LayoutElement] = []
        var resultSet = Set<ObjectIdentifier>()
        Self.findDuplicatedElements(in: self, workingSet: &workingSet, result: &result, resultSet: &resultSet)
        return result.isEmpty ? nil : result
    }

    private static func findDuplicatedElements(
        in spec: any LayoutContainer, workingSet: inout Set<ObjectIdentifier>,
        result: inout [any LayoutElement], resultSet: inout Set<ObjectIdentifier>
    ) {
        for child in spec.children {
            let id = ObjectIdentifier(child)
            if !workingSet.insert(id).inserted {
                if resultSet.insert(id).inserted {
                    result.append(child)
                }
            } else if let childSpec = child as? any LayoutContainer {
                findDuplicatedElements(in: childSpec, workingSet: &workingSet, result: &result, resultSet: &resultSet)
            }
        }
    }
}

public enum LayoutContainerAsciiArt {
    public static func string(
        children: [any LayoutElement], parentName: String, direction: Axis = .horizontal
    ) -> String {
        let childStrings = children.map(\.asciiArtString)
        return direction == .horizontal
            ? AsciiArtBoxCreator.horizontalBoxString(children: childStrings, parent: parentName)
            : AsciiArtBoxCreator.verticalBoxString(children: childStrings, parent: parentName)
    }
}

public final class EmptyLayout: LayoutContainer {
    public let core = LayoutContainerCore()
    public init() {}

    public func computeLayout(sizeRange: SizeRange) -> ComputedLayout {
        ComputedLayout(element: self, size: sizeRange.min)
    }
}

final class NullLayout: LayoutContainer {
    let core = LayoutContainerCore()

    static let shared: NullLayout = {
        let spec = NullLayout()
        spec.isMutable = false
        return spec
    }()

    private init() {}

    func computeLayout(sizeRange: SizeRange) -> ComputedLayout {
        ComputedLayout(element: self, size: .zero)
    }
}
