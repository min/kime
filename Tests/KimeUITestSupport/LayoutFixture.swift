import Foundation
import KimeDisplay
import KimeLayout
import UIKit

// Upstream: Tests/ASTLayoutFixture.h / .mm.

/// A desired layout of `LayoutTestNode`s plus the size ranges each node is expected to be measured
/// with (upstream `ASTLayoutFixture`).
public final class LayoutFixture {
    /// The layout this fixture describes; its root element is the root node.
    public var layout: ComputedLayout?

    /// Layout providers to install on parent nodes in `apply()`.
    public private(set) var layoutSpecBlocks: [ObjectIdentifier: (node: Node, block: LayoutProvider)] = [:]

    private var sizeRanges: [ObjectIdentifier: [SizeRange]] = [:]
    private var returnedSizes: [ObjectIdentifier: CGSize] = [:]

    public init() {}

    /// The root node (upstream `rootNode`).
    public var rootNode: LayoutTestNode {
        layout!.element as! LayoutTestNode
    }

    /// Every node in the layout (upstream `allNodes`).
    public var allNodes: [LayoutTestNode] {
        var result: [LayoutTestNode] = []
        var seen = Set<ObjectIdentifier>()
        for layout in allLayouts() {
            if let node = layout.element as? LayoutTestNode, seen.insert(ObjectIdentifier(node)).inserted {
                result.append(node)
            }
        }
        return result
    }

    /// The sublayout describing `node` (upstream `layoutForNode:`).
    public func layout(for node: LayoutTestNode) -> ComputedLayout? {
        allLayouts().first { $0.elementID == ObjectIdentifier(node) }
    }

    /// Sets the layout spec block for `node`.
    public func setLayoutSpecBlock(_ block: @escaping LayoutProvider, for node: Node) {
        layoutSpecBlocks[ObjectIdentifier(node)] = (node, block)
    }

    /// Records an expected size range for `node` (upstream `addSizeRange:forNode:`).
    public func addSizeRange(_ sizeRange: SizeRange, for node: LayoutTestNode) {
        sizeRanges[ObjectIdentifier(node), default: []].append(sizeRange)
    }

    /// Overrides the size `node` returns (upstream `setReturnedSize:forNode:`).
    public func setReturnedSize(_ size: CGSize, for node: LayoutTestNode) {
        returnedSizes[ObjectIdentifier(node)] = size
    }

    /// The first expected size range for `node` (upstream `firstSizeRangeForNode:`).
    public func firstSizeRange(for node: LayoutTestNode) -> SizeRange {
        sizeRanges[ObjectIdentifier(node)]?.first ?? .zero
    }

    /// Calls `body` with each node and each of its expected size ranges.
    public func withSizeRangesForAllNodes(_ body: (LayoutTestNode, SizeRange) -> Void) {
        for node in allNodes {
            for range in sizeRanges[ObjectIdentifier(node)] ?? [] {
                body(node, range)
            }
        }
    }

    /// Calls `body` with each expected size range for `node`.
    public func withSizeRanges(for node: LayoutTestNode, _ body: (SizeRange) -> Void) {
        for range in sizeRanges[ObjectIdentifier(node)] ?? [] {
            body(range)
        }
    }

    /// Installs the layout spec blocks (turning on automatic subnode management) and sets each leaf
    /// node's `testSize` from the layout (upstream `apply`).
    public func apply() {
        for (_, entry) in layoutSpecBlocks {
            entry.node.managesSubnodes = true
            entry.node.layoutProvider = entry.block
            entry.node.setNeedsLayout()
        }
        if let layout {
            setTestSizes(in: layout)
        }
    }

    private func setTestSizes(in layout: ComputedLayout) {
        guard let node = layout.element as? LayoutTestNode else { return }
        if layout.sublayouts.isEmpty {
            node.testSize = returnedSizes[ObjectIdentifier(node)] ?? layout.size
        } else {
            node.testSize = .zero
            for sublayout in layout.sublayouts {
                setTestSizes(in: sublayout)
            }
        }
    }

    private func allLayouts() -> [ComputedLayout] {
        guard let layout else { return [] }
        var result: [ComputedLayout] = []
        func collect(_ layout: ComputedLayout) {
            result.append(layout)
            layout.sublayouts.forEach(collect)
        }
        collect(layout)
        return result
    }
}
