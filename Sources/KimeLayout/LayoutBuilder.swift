import CoreGraphics

/// The value a layout body returns: the root element of the layout, usually a layout container.
public typealias LayoutBody = any LayoutElement

/// Builds layout elements from a closure of element statements (`if`, `if let`, `switch`, `for`,
/// optional elements and arrays of elements are supported).
@resultBuilder public enum LayoutBuilder {
    public struct Component: Sendable {
        @usableFromInline enum Storage: Sendable {
            case empty
            case one(any LayoutElement)
            case many([any LayoutElement])
        }

        @usableFromInline var storage: Storage

        @inlinable init(_ storage: Storage) {
            self.storage = storage
        }

        @inlinable var count: Int {
            switch storage {
            case .empty: 0
            case .one: 1
            case .many(let elements): elements.count
            }
        }

        @inlinable var elements: [any LayoutElement] {
            switch storage {
            case .empty: []
            case .one(let element): [element]
            case .many(let elements): elements
            }
        }
    }

    // MARK: Expressions

    @inlinable public static func buildExpression(_ element: any LayoutElement) -> Component {
        Component(.one(element))
    }

    @inlinable public static func buildExpression(_ element: (any LayoutElement)?) -> Component {
        element.map { Component(.one($0)) } ?? Component(.empty)
    }

    @inlinable public static func buildExpression(_ elements: [any LayoutElement]) -> Component {
        elements.isEmpty ? Component(.empty) : Component(.many(elements))
    }

    // MARK: Blocks

    @inlinable public static func buildBlock() -> Component {
        Component(.empty)
    }

    @inlinable public static func buildBlock(_ c0: Component) -> Component {
        c0
    }

    @inlinable public static func buildBlock(_ c0: Component, _ c1: Component) -> Component {
        if case .one(let e0) = c0.storage, case .one(let e1) = c1.storage {
            return Component(.many([e0, e1]))
        }
        return concatenate([c0, c1])
    }

    @inlinable public static func buildBlock(_ c0: Component, _ c1: Component, _ c2: Component) -> Component {
        if case .one(let e0) = c0.storage, case .one(let e1) = c1.storage, case .one(let e2) = c2.storage {
            return Component(.many([e0, e1, e2]))
        }
        return concatenate([c0, c1, c2])
    }

    @inlinable
    public static func buildBlock(_ c0: Component, _ c1: Component, _ c2: Component, _ c3: Component) -> Component {
        if case .one(let e0) = c0.storage, case .one(let e1) = c1.storage, case .one(let e2) = c2.storage,
           case .one(let e3) = c3.storage {
            return Component(.many([e0, e1, e2, e3]))
        }
        return concatenate([c0, c1, c2, c3])
    }

    @inlinable public static func buildBlock(
        _ c0: Component, _ c1: Component, _ c2: Component, _ c3: Component, _ c4: Component
    ) -> Component {
        if case .one(let e0) = c0.storage, case .one(let e1) = c1.storage, case .one(let e2) = c2.storage,
           case .one(let e3) = c3.storage, case .one(let e4) = c4.storage {
            return Component(.many([e0, e1, e2, e3, e4]))
        }
        return concatenate([c0, c1, c2, c3, c4])
    }

    @inlinable public static func buildBlock(
        _ c0: Component, _ c1: Component, _ c2: Component, _ c3: Component, _ c4: Component, _ c5: Component
    ) -> Component {
        if case .one(let e0) = c0.storage, case .one(let e1) = c1.storage, case .one(let e2) = c2.storage,
           case .one(let e3) = c3.storage, case .one(let e4) = c4.storage, case .one(let e5) = c5.storage {
            return Component(.many([e0, e1, e2, e3, e4, e5]))
        }
        return concatenate([c0, c1, c2, c3, c4, c5])
    }

    @inlinable public static func buildBlock(
        _ c0: Component, _ c1: Component, _ c2: Component, _ c3: Component, _ c4: Component, _ c5: Component,
        _ c6: Component
    ) -> Component {
        if case .one(let e0) = c0.storage, case .one(let e1) = c1.storage, case .one(let e2) = c2.storage,
           case .one(let e3) = c3.storage, case .one(let e4) = c4.storage, case .one(let e5) = c5.storage,
           case .one(let e6) = c6.storage {
            return Component(.many([e0, e1, e2, e3, e4, e5, e6]))
        }
        return concatenate([c0, c1, c2, c3, c4, c5, c6])
    }

    @inlinable public static func buildBlock(
        _ c0: Component, _ c1: Component, _ c2: Component, _ c3: Component, _ c4: Component, _ c5: Component,
        _ c6: Component, _ c7: Component
    ) -> Component {
        if case .one(let e0) = c0.storage, case .one(let e1) = c1.storage, case .one(let e2) = c2.storage,
           case .one(let e3) = c3.storage, case .one(let e4) = c4.storage, case .one(let e5) = c5.storage,
           case .one(let e6) = c6.storage, case .one(let e7) = c7.storage {
            return Component(.many([e0, e1, e2, e3, e4, e5, e6, e7]))
        }
        return concatenate([c0, c1, c2, c3, c4, c5, c6, c7])
    }

    @inlinable public static func buildBlock(
        _ c0: Component, _ c1: Component, _ c2: Component, _ c3: Component, _ c4: Component, _ c5: Component,
        _ c6: Component, _ c7: Component, _ c8: Component
    ) -> Component {
        if case .one(let e0) = c0.storage, case .one(let e1) = c1.storage, case .one(let e2) = c2.storage,
           case .one(let e3) = c3.storage, case .one(let e4) = c4.storage, case .one(let e5) = c5.storage,
           case .one(let e6) = c6.storage, case .one(let e7) = c7.storage, case .one(let e8) = c8.storage {
            return Component(.many([e0, e1, e2, e3, e4, e5, e6, e7, e8]))
        }
        return concatenate([c0, c1, c2, c3, c4, c5, c6, c7, c8])
    }

    @inlinable public static func buildBlock(
        _ c0: Component, _ c1: Component, _ c2: Component, _ c3: Component, _ c4: Component, _ c5: Component,
        _ c6: Component, _ c7: Component, _ c8: Component, _ c9: Component
    ) -> Component {
        if case .one(let e0) = c0.storage, case .one(let e1) = c1.storage, case .one(let e2) = c2.storage,
           case .one(let e3) = c3.storage, case .one(let e4) = c4.storage, case .one(let e5) = c5.storage,
           case .one(let e6) = c6.storage, case .one(let e7) = c7.storage, case .one(let e8) = c8.storage,
           case .one(let e9) = c9.storage {
            return Component(.many([e0, e1, e2, e3, e4, e5, e6, e7, e8, e9]))
        }
        return concatenate([c0, c1, c2, c3, c4, c5, c6, c7, c8, c9])
    }

    @inlinable public static func buildBlock(_ components: Component...) -> Component {
        concatenate(components)
    }

    @inlinable static func concatenate(_ components: [Component]) -> Component {
        let count = components.reduce(0) { $0 + $1.count }
        guard count > 0 else { return Component(.empty) }
        var elements: [any LayoutElement] = []
        elements.reserveCapacity(count)
        for component in components {
            switch component.storage {
            case .empty: break
            case .one(let element): elements.append(element)
            case .many(let more): elements.append(contentsOf: more)
            }
        }
        return Component(.many(elements))
    }

    // MARK: Control flow

    @inlinable public static func buildOptional(_ component: Component?) -> Component {
        component ?? Component(.empty)
    }

    @inlinable public static func buildEither(first component: Component) -> Component {
        component
    }

    @inlinable public static func buildEither(second component: Component) -> Component {
        component
    }

    @inlinable public static func buildArray(_ components: [Component]) -> Component {
        concatenate(components)
    }

    @inlinable public static func buildLimitedAvailability(_ component: Component) -> Component {
        component
    }

    // MARK: Final results

    @inlinable public static func buildFinalResult(_ component: Component) -> [any LayoutElement] {
        component.elements
    }

    @inlinable public static func buildFinalResult(_ component: Component) -> any LayoutElement {
        switch component.storage {
        case .one(let element): element
        case .empty: EmptyLayout()
        case .many(let elements): WrapperLayout(elements: elements)
        }
    }

    @inlinable @_disfavoredOverload public static func buildFinalResult(_ component: Component)
        -> (any LayoutContainer)? {
        switch component.storage {
        case .empty: nil
        case .one(let element): container(body: element)
        case .many(let elements): WrapperLayout(elements: elements)
        }
    }

    @inlinable @_disfavoredOverload public static func buildFinalResult(_ component: Component) -> any LayoutContainer {
        switch component.storage {
        case .empty: EmptyLayout()
        case .one(let element): container(body: element)
        case .many(let elements): WrapperLayout(elements: elements)
        }
    }

    @inlinable public static func container(body: LayoutBody) -> any LayoutContainer {
        (body as? any LayoutContainer) ?? WrapperLayout(element: body)
    }
}
