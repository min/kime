# KimeMacros

`@NodeLayout` lets a `DisplayNode` or `CellNode` subclass describe its children with a Swift `body`. At compile time, it connects that body to Kime’s layout system and enables automatic management of the child nodes. The macro ships as an optional package and uses SwiftSyntax at build time.

## Installation

Use Swift 6.2 or later and an iOS 26 or tvOS 26 deployment target. The macro package depends on the Kime checkout two directories above it. Add both packages **from the same local checkout**. Run this command from your app repository’s root to use the paths below.

```sh
git clone https://github.com/minimal-labs/kime.git Vendor/kime
```

In Xcode, use **File → Add Package Dependencies… → Add Local…** for `Vendor/kime` and `Vendor/kime/Integrations/KimeMacros`. Add the **Kime** and **KimeMacros** products to the target that declares the node. If the project already references Kime by URL, switch that reference to the local checkout so both products use the same copy.

For a Swift package, declare both dependencies in the manifest and add both products to the app target.

```swift
dependencies: [
    .package(path: "Vendor/kime"),
    .package(path: "Vendor/kime/Integrations/KimeMacros"),
],
targets: [
    .target(name: "App", dependencies: [
        .product(name: "Kime", package: "kime"),
        .product(name: "KimeMacros", package: "KimeMacros"),
    ]),
]
```

## Declare a body

Store the nodes the layout will display. Here the headline and byline keep their identities across layout passes. Kime measures the column again when the available size changes.

```swift
import Kime
import KimeMacros
import UIKit

@NodeLayout
final class ArticleHeaderNode: DisplayNode {
    private let headline: TextNode
    private let byline: TextNode

    nonisolated init(headline: String, byline: String) {
        self.headline = TextNode(headline, font: .preferredFont(forTextStyle: .headline), color: .label)
        self.byline = TextNode(byline, font: .preferredFont(forTextStyle: .subheadline), color: .secondaryLabel)
        super.init()
    }

    nonisolated var body: LayoutBody {
        Column(alignment: .leading, spacing: 4) {
            headline
            byline
        }
        .padding(12)
    }
}
```

The macro attaches `@LayoutBuilder` to `body` and generates a `nonisolated` override of `layoutSpecThatFits(_:)`. Supply only the body when using the macro. If the class declares its own designated initializer, the expansion sets `automaticallyManagesSubnodes` after `super.init`. A convenience initializer delegates to the designated one. A class with default values for its stored properties and no initializer receives a generated `init()` that calls `super.init()`.

## Adapt to the available width

Replace the property above with a method when layout depends on the incoming `SizeRange`. Here a compact header stacks its labels and a wide header aligns their first baselines.

```swift
nonisolated func body(_ size: SizeRange) -> LayoutBody {
    if size.max.width >= 480 {
        Row(alignment: .firstBaseline, spacing: 12) {
            headline.flexShrink(1)
            byline
        }
        .padding(12)
    } else {
        Column(alignment: .leading, spacing: 4) {
            headline
            byline
        }
        .padding(12)
    }
}
```

## Work across actor boundaries

The controller, UIKit view and layer, and lifecycle callbacks such as `didLoad()` belong to the main actor. Node creation and measurement can happen on other threads. Put content needed during measurement in immutable `Sendable` values, stored child nodes, or synchronized node state. Read the supplied size to make layout decisions. Put work that needs the loaded view in `didLoad()`.

An explicit `nonisolated` body is called directly. For a body with implicit main-actor isolation, the macro type-checks a nonisolated copy for the layout pass. If the compiler flags a main-actor access in the expansion, inspect the corresponding expression in `body`. Xcode’s **Expand Macro** action shows the generated declarations.

## Try it in a feed

In the sample gallery, **Builder** opens the reading list with `MacroArticleCellNode`. **Manual** opens it with `ManualArticleCellNode`. Both expose `body: LayoutBody` and use the same `ArticleContent.body` for the thumbnail, headline, and byline. [Reading-list walkthrough](../../Docs/ReadingList.md) · [Macro expansion tests](Tests/KimeMacrosExpansionTests/NodeLayoutExpansionTests.swift)
