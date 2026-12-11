import KimeCore
import KimeLayout
import Synchronization
import UIKit

public extension TraitCollection {
    /// The value of every trait Kime models, read from `uiTraitCollection`. `containerSize` is zero.
    init(uiTraitCollection: UITraitCollection) {
        self.init()
        horizontalSizeClass = SizeClass(rawValue: uiTraitCollection.horizontalSizeClass.rawValue) ?? .unspecified
        verticalSizeClass = SizeClass(rawValue: uiTraitCollection.verticalSizeClass.rawValue) ?? .unspecified
        displayScale = uiTraitCollection.displayScale
        displayGamut = DisplayGamut(rawValue: uiTraitCollection.displayGamut.rawValue) ?? .unspecified
        userInterfaceIdiom = UserInterfaceIdiom(rawValue: uiTraitCollection.userInterfaceIdiom.rawValue) ?? .unspecified
        forceTouchCapability = ForceTouchCapability(rawValue: uiTraitCollection.forceTouchCapability.rawValue) ??
            .unknown
        layoutDirection = LayoutDirection(rawValue: uiTraitCollection.layoutDirection.rawValue) ?? .unspecified
        userInterfaceStyle = UserInterfaceStyle(rawValue: uiTraitCollection.userInterfaceStyle.rawValue) ?? .unspecified
        preferredContentSizeCategory = ContentSizeCategory(
            rawValue: uiTraitCollection.preferredContentSizeCategory.rawValue
        )
        #if !os(tvOS)
            userInterfaceLevel = UserInterfaceLevel(rawValue: uiTraitCollection.userInterfaceLevel.rawValue)
                ?? .unspecified
        #endif
        accessibilityContrast = AccessibilityContrast(rawValue: uiTraitCollection.accessibilityContrast.rawValue)
            ?? .unspecified
        legibilityWeight = LegibilityWeight(rawValue: uiTraitCollection.legibilityWeight.rawValue) ?? .unspecified
    }

    /// A `UITraitCollection` with every trait set from this value (`containerSize` is dropped).
    var uiTraitCollection: UITraitCollection {
        var key = self
        key.containerSize = .zero
        return UITraitCollectionCache.shared.collection(for: key)
    }

    fileprivate var makeUITraitCollection: UITraitCollection {
        var collections = [
            UITraitCollection(horizontalSizeClass: .init(rawValue: horizontalSizeClass.rawValue) ?? .unspecified),
            UITraitCollection(verticalSizeClass: .init(rawValue: verticalSizeClass.rawValue) ?? .unspecified),
            UITraitCollection(displayScale: displayScale),
            UITraitCollection(displayGamut: .init(rawValue: displayGamut.rawValue) ?? .unspecified),
            UITraitCollection(userInterfaceIdiom: .init(rawValue: userInterfaceIdiom.rawValue) ?? .unspecified),
            UITraitCollection(forceTouchCapability: .init(rawValue: forceTouchCapability.rawValue) ?? .unknown),
            UITraitCollection(layoutDirection: .init(rawValue: layoutDirection.rawValue) ?? .unspecified),
            UITraitCollection(userInterfaceStyle: .init(rawValue: userInterfaceStyle.rawValue) ?? .unspecified),
            UITraitCollection(
                preferredContentSizeCategory: .init(rawValue: preferredContentSizeCategory.rawValue)
            ),
            UITraitCollection(accessibilityContrast: .init(rawValue: accessibilityContrast.rawValue) ?? .unspecified),
            UITraitCollection(legibilityWeight: .init(rawValue: legibilityWeight.rawValue) ?? .unspecified),
        ]
        #if !os(tvOS)
            collections.append(
                UITraitCollection(userInterfaceLevel: .init(rawValue: userInterfaceLevel.rawValue) ?? .unspecified)
            )
        #endif
        return TraitCollectionMerging.merge(collections)
    }
}

/// Round-robin cache of the last 4 `TraitCollection` -> `UITraitCollection` conversions.
private final class UITraitCollectionCache: Sendable {
    static let shared = UITraitCollectionCache()
    private static let capacity = 4

    private struct State {
        var entries: [(key: TraitCollection, value: UITraitCollection)] = []
        var nextReplaced = 0
    }

    private let state = Mutex(State())

    func collection(for key: TraitCollection) -> UITraitCollection {
        if let cached = state.withLock({ state in state.entries.first { $0.key == key }?.value }) {
            return cached
        }
        let value = key.makeUITraitCollection
        state.withLock { state in
            if state.entries.count < Self.capacity {
                state.entries.append((key, value))
            } else {
                state.entries[state.nextReplaced] = (key, value)
                state.nextReplaced = (state.nextReplaced + 1) % Self.capacity
            }
        }
        return value
    }
}

/// Nonisolated merge via protocol witness so deprecated `UITraitCollection(traitsFrom:)` does not warn.
private protocol TraitCollectionMergingProtocol {
    func merge(_ collections: [UITraitCollection]) -> UITraitCollection
}

private struct TraitCollectionMergingImpl: TraitCollectionMergingProtocol {
    @available(iOS, deprecated: 17.0)
    @available(tvOS, deprecated: 17.0) func merge(_ collections: [UITraitCollection]) -> UITraitCollection {
        UITraitCollection(traitsFrom: collections)
    }
}

private enum TraitCollectionMerging {
    static func merge(_ collections: [UITraitCollection]) -> UITraitCollection {
        let merging: any TraitCollectionMergingProtocol = TraitCollectionMergingImpl()
        return merging.merge(collections)
    }
}

package extension UIColor {
    /// The colour resolved for `traitCollection`.
    func resolved(for traitCollection: TraitCollection) -> UIColor {
        resolvedColor(with: traitCollection.uiTraitCollection)
    }
}
