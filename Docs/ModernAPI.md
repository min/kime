# The modern API layer

See the [migration guide](Migration.md) for the preferred spellings and changes since 0.1.0.

A `LayoutContainer` describes how to measure and place its children. For example, `Row` and
`Column` create a `StackLayout`. Measurement returns a `ComputedLayout` with sizes and positions. Diffable data
sources apply snapshot edits through the batch updates used by tables and collections. For a
runnable example that combines both APIs, see the [reading-list walkthrough](ReadingList.md).

| Piece | Where | Depends on |
|---|---|---|
| Layout builder: `Row`/`Column`/`Layers`/`Space`/`FlowRow`/`GridLayout`, modifiers | `Sources/KimeLayout/LayoutBuilder*.swift`, `GridLayoutBuilder.swift`, `LayoutModifiers.swift` | nothing new (UIKit-free, host-testable) |
| Grid and layer layouts with child alignment | `Sources/KimeLayout/GridLayout.swift`, `LayersLayout.swift`, `LayoutAlignment.swift` | nothing new |
| Node entry points: `HasLayoutBody`, `set(layoutProvider:)` | `Sources/KimeDisplay/DisplayNode+LayoutBuilder.swift` | KimeLayout |
| `ListSnapshot` and its diff | `Sources/KimeData/ListSnapshot*.swift`, `KeyedDiffing.swift` | nothing new (UIKit-free) |
| `CollectionDiffableDataSource`, `TableDiffableDataSource` | `Sources/KimeLists/Diffable/` | KimeData |
| Conveniences | `Sources/KimeText/Modern/`, `Sources/KimeNodes/Modern/`, `Sources/KimeControllers/NodeViewController+Modern.swift` | |
| `@NodeLayout` macro | `Integrations/KimeMacros/` (separate package) | Kime at `../..`, swift-syntax |
| Client usage | `Sources/KimeClientConformance/ModernAPIClient.swift`, `LayoutNamesClient.swift` | |
| Both syntaxes side by side, and a grid screen | `Examples/LayoutSpecExamples` (Manual / Builder menu) | |

The builder's *shape* follows Meta's [QuickLayout](https://github.com/meta/QuickLayout): a result
builder of containers, chained modifiers, a `body` on the node (credited in `NOTICE`; no
QuickLayout code is included). Its *names* do not: the containers are Kime's own, chosen so that
none collides with SwiftUI or UIKit (see [Naming](#naming)).

---

## 1. Layout builder

### Design

`@LayoutBuilder` is a result builder. Its containers are plain functions that return the existing
spec types: `Row {…}` returns a `StackLayout`, `.padding(12)` returns an `InsetLayout`,
`.overlay {…}` returns an `OverlayLayout`. The two containers with no Texture equivalent,
`GridLayout` and `Layers(alignment:)`, return two new specs, `GridLayout` and
`LayersLayout`, which are ordinary `LayoutContainer`s usable by hand too. The style modifiers
(`.flexGrow(1)`, `.frame(…)`, `.alignSelf(…)`) set the element's existing `style` and return the
same element. Nothing is evaluated lazily and there is no intermediate tree: a builder layout is
the hand-written spec tree, built with the same allocations.

- **Same tree.** `LayoutBuilderTests` compares the builder and hand-written forms of twelve fixtures
  (the six LayoutSpecExamples screens, the feed cell, a card, a tag flow, a toolbar, a settings
  grid and a grid of badged thumbnails): the spec trees match structurally (spec types,
  configuration, style values, leaves), and so do the computed frames.
- **Same speed.** The block builders have fixed arities with a fast path for the common case of
  one element per statement, so a block becomes a single array literal. See
  [Performance](#7-performance).
- **Off the main thread.** The builder, the containers and the modifiers are `nonisolated` and
  only use `Sendable` values. A layout can be built in `layoutSpecThatFits(_:)`, in a node block
  or in a detached task (`LayoutBuilderTests.concurrentUse`, `ModernAPIClient.measureOffMain`).
- **Control flow.** `if`/`else`, `switch`, `for … in`, optionals (`avatar?`), arrays (`badges`),
  `if #available`. An empty branch contributes nothing. A spec-returning builder whose body comes
  out empty returns `nil`.

### Vocabulary

| Kime builder | Builds | SwiftUI / QuickLayout counterpart |
|---|---|---|
| `Row(alignment: .center, spacing: 0, justify: .start) {}` | `StackLayout(.horizontal)`, children **centred vertically** | `HStack` |
| `Column(alignment: .center, spacing: 0, justify: .start) {}` | `StackLayout(.vertical)`, children **centred horizontally** | `VStack` |
| `Layers {}` | `WrapperLayout`: each child gets the whole range and sits top-left; size of the largest | `ZStack` (not aligned) |
| `Layers(alignment: .bottomTrailing) {}` | `LayersLayout`: size of the largest child, each child aligned in it (nine positions, per-axis stretch) | `ZStack(alignment:)` |
| `GridLayout(columns: [.fixed(points: 80), .flexible()], spacing: 8) { CellRow {…} }` | `GridLayout`: column tracks, explicit rows and/or flowing cells | `Grid { GridRow {…} }` |
| `GridLayout(columnCount: 3) { for p in photos { p } }` | `GridLayout` of three equal flexible columns | `LazyVGrid` (not lazy) |
| `FlowRow(itemAlignment:lineAlignment:justify:itemSpacing:lineSpacing:) {}` | wrapping horizontal `StackLayout` (`flexWrap: .wrap`) | QuickLayout `HFlow` |
| `FlowColumn(…) {}` | wrapping vertical `StackLayout` | QuickLayout `VFlow` |
| `Stack(direction:…) {}` | `StackLayout` with every parameter and its defaults (`alignItems: .stretch`) | (none) |
| `AbsoluteLayout(sizing:) {}` | `AbsoluteLayout` | (none) |
| `Space()` / `Space(length: 8)` / `Space(minLength: 8)` | `EmptyLayout` with flexGrow 1 / flexBasis 8 / both | `Spacer` |
| `.padding(length: 12)`, `.padding(edges: .horizontal, length: 16)`, `.padding(insets:)`, `.padding(top:left:bottom:right:)` | `InsetLayout` | `.padding` |
| `.frame(width:height:)`, `.frame(size:)`, `.frame(minWidth:maxWidth:minHeight:maxHeight:)` | `style.width` … `style.maxHeight` | `.frame` |
| `.resizable()` | flexGrow 1, flexShrink 1, alignSelf `.stretch` | QuickLayout `.resizable()` |
| `.aspectRatio(widthOverHeight: 16/9)` (width / height) / `.ratio(heightOverWidth: 0.5)` (height / width, Texture's) | `RatioLayout` | `.aspectRatio` |
| `.overlay {}` / `.background {}` | `OverlayLayout` / `BackgroundLayout` | the same |
| `.centered()`, `.aligned(horizontal:vertical:)`, `.corner(location: .topRight) {}` | `CenterLayout`, `RelativeLayout`, `CornerLayout` | (none) |
| `.flex(grow:)`, `.flex(shrink:)`, `.flex(basis:)`, `.alignSelf(alignment:)`, `.spacing(before:)`, `.spacing(after:)`, `.position(x:y:)` | style | (none) |
| `.gridCell(alignment:)`, `.grid(columnSpan:)` | `style.gridCell`, read by `GridLayout` | `.gridCellAnchor`, `.gridCellColumns` |
| `.layoutPriority(_:)` | **not provided** | see below |

Alignment types: `RowAlignment` (`.top`, `.center`, `.bottom`, `.stretch`, `.firstBaseline`,
`.lastBaseline`), `ColumnAlignment` (`.leading`, `.center`, `.trailing`, `.stretch`) and, for
`Layers` and `GridLayout`, `LayoutAlignment` (`.topLeading` … `.bottomTrailing`, `.stretch`, or
`LayoutAlignment(horizontal:vertical:)` with `.stretch` per axis). Grid tracks: `GridTrack`
(`.fixed(points)`, `.flexible(weight:)`, `.fraction(f)`).

### Cross-axis alignment: centre by default

**`Row` and `Column` centre their children on the cross axis.** `Row { a; b }` is
`StackLayout(direction: .horizontal, alignItems: .center)`, not `StackLayout`'s own
`.stretch`. One line gets Texture's behaviour back:

```swift
Row(alignment: .stretch) { … }      // children as tall as the row, like StackLayout
Column(alignment: .stretch) { … }   // children as wide as the column
```

**Moving from `StackLayout`.** `StackLayout(direction: .vertical, spacing: 8,
justifyContent: .center, children: [a, b])` becomes
`Column(alignment: .stretch, spacing: 8, justify: .center) { a; b }`. Keep `alignment: .stretch`
wherever the hand-written spec relied on the default (a separator or an image without an intrinsic
width that should fill the stack, a text node that should wrap at the stack's width); everything
else, including the children's flex styles and `alignSelf`, carries over unchanged. `Stack(…)`
keeps every `StackLayout` default, for a literal translation. The builder versions of the
example screens (`Examples/LayoutSpecExamples/LayoutSpecExamples/LayoutExampleNode+Builder.swift`)
are worked examples: five of the six say `alignment: .stretch` somewhere.

### Other differences you should know about

- **`Layers` without an alignment is what `ZStack {}` was**: a `WrapperLayout`, children
  top-left, each measured with the whole constrained range (so at least the range's minimum
  size). Give an alignment for SwiftUI's `ZStack` behaviour. The default stays top-left for
  compatibility, although centre is what most overlay-style uses want (a badge centred on an
  avatar, a spinner over content): write `Layers(alignment: .center)` explicitly, and use
  `.overlay {}` when one element should be stretched exactly over another.
- **`.resizable()` maps onto flexbox.** On an image it does not mean "scale the bitmap". It means
  "grow and shrink along the stack and stretch across it", which is what makes a QuickLayout
  view expand.
- **`.layoutPriority` is left out.** In SwiftUI it orders which child gets space first. Flexbox
  has no ordering, only grow and shrink weights, so any mapping (for example, priority to
  flexShrink 0) would behave differently from SwiftUI in some layouts. Use
  `.flexShrink(0)` / `.flexGrow(1)` directly.
- **Right-to-left.** Neither the stacks nor the grid mirror under a right-to-left trait
  collection (Texture's stacks never did); `.leading` is the left edge.

### Naming

Concrete containers use names such as `StackLayout`, `InsetLayout`, and `OverlayLayout`.
The former `LayoutSpec` protocol and names ending in `LayoutSpec` are deprecated aliases.
Existing overrides of `layoutSpecThatFits(_:)` can return `(any LayoutContainer)?`.
Both `GridLayout` and `AbsoluteLayout` accept children directly or through a trailing closure.

**No public name of the builder collides with SwiftUI or UIKit**, so a file that imports SwiftUI,
UIKit and Kime uses every container unqualified, next to SwiftUI's `HStack` and `Spacer`.
`Sources/KimeClientConformance/LayoutNamesClient.swift` does exactly that with every container,
alignment, track, builder type and modifier, and is compiled for iOS and tvOS on every gate, so a
collision is a build failure.

- **`Row`, `Column`** instead of `HStack`/`VStack`: shorter, and they say what they build.
- **`Layers`** instead of `ZStack`: the children are drawn back to front.
- **`Space`** instead of `Spacer`.
- **`FlowRow`, `FlowColumn`** instead of `HFlow`/`VFlow`, to match `Row`/`Column`.
- **`GridLayout` and `CellRow`** instead of `Grid`/`GridRow` (both SwiftUI). `GridLayout` reads
  like the existing `AbsoluteLayout` and leaves the bare noun alone. For the row, `GridLine` was
  considered and rejected: in CSS grid, whose track vocabulary (fixed, `fr`, fractions) this grid
  uses, a *grid line* is the boundary between tracks, not a row. `CellRow` says what it is, a row
  of cells, and cannot be mistaken for the `Row` stack.
- `Stack`, `AbsoluteLayout`, `LayoutBuilder`, `LayoutBody`, `HasLayoutBody`, `LayoutAlignment`,
  `GridTrack`, `PaddingEdges` and the modifiers do not collide and keep their names.

The engine's computed layout and inset types are named `ComputedLayout` and `LayoutInsets` (and
`TraitCollection`'s companion enums are nested inside `TraitCollection`), so they also resolve
unqualified alongside SwiftUI's `Layout`, `EdgeInsets`, `UserInterfaceSizeClass`,
`LegibilityWeight`, and `ContentSizeCategory`.

### Grid

```swift
GridLayout(columns: [.fixed(points: 80), .flexible()], rowSpacing: 10, columnSpacing: 12, alignment: .leading) {
    CellRow { nameLabel; nameField }
    CellRow { mailLabel; mailField.gridCell(alignment: .stretch) }
    notes.grid(columnSpan: 2)
}

GridLayout(columnCount: 3, spacing: 2, alignment: .stretch) {
    for photo in photos { photo.ratio(heightOverWidth: 1) }
}
```

**Placement.** Row-major. A `CellRow` always begins a new row, and what follows it begins the
next one; loose cells flow left to right and wrap at the column count. An explicit row shorter
than the column count leaves the rest of the row empty; a longer one wraps. A cell with
`.gridColumnSpan(n)` takes `n` adjacent columns (clamped to the column count) and moves to the
next row if it does not fit in the current one. (SwiftUI's `Grid` instead stretches a loose view
across the whole width.)

**Column widths.** `.fixed(p)` is `p` points. With a bounded maximum width, `.fraction(f)` is `f`
of the *available* width (the maximum width minus the column spacing, so two `.fraction(0.5)`
columns fill the grid exactly) and `.flexible(weight:)` columns share what is left by weight. A
grid with any non-fixed column is therefore as wide as its maximum width: unlike `flexGrow` in a
stack, which grows only up to the *minimum* width, flexible columns fill the *maximum*. When the
fixed and fraction columns do not fit, flexible columns get zero and the grid overflows (fixed
columns never shrink). A grid of fixed columns only is as wide as its columns and spacing.

**Unbounded width** (for example a grid directly inside a `Row`, whose children are measured with
an unbounded width along the row): a flexible or fraction column is as wide as its widest
single-column cell, measured with an unbounded width; spanning cells do not size columns. If that
is narrower than the range's minimum width, the columns are resolved as if the width were bounded
at the minimum. So in a `Row`, give the grid `.flexGrow(1)`: the row then measures it again at its
share of the width, and the flexible columns fill it.

**Rows.** Each cell is measured with its cell's width as the maximum (and minimum, when it
stretches horizontally), a minimum height of zero and the grid's maximum height. A row is as tall
as its tallest cell; cells that stretch vertically are measured again at the row's height.

**Size and alignment.** Columns and rows plus spacing, clamped to the constrained range; extra
space goes after the last column and row, content that does not fit overflows. An empty grid takes
the minimum size. Each cell is aligned in its cell by its `.gridCellAlignment` or the grid's
`alignment` (default `.center`, like `Row` and `Column`; `.stretch` fills the cell). Positions
are pixel-rounded, sublayouts are in child order, and measurement runs on whatever thread asks, so
the grid works with asynchronous measurement, layout transitions and
`automaticallyManagesSubnodes` like any spec (`GridLayoutNodeTests`, on real display nodes).

**By hand:** `GridLayout(columns:rowSpacing:columnSpacing:alignment:children:rowStarts:)` (flat,
with optional indices that begin a row) or `GridLayout(columns:…, rows: [[a, b], [c]])`; per-cell
options are `child.style.gridCell`.

**Tests.** `GridLayoutSpecTests`: exact frames for 17 combinations of track kinds (fixed,
flexible with weights, fractions, mixed) × spacing × alignment × constrained size (bounded,
unbounded, unbounded with a minimum, too narrow, too short, minimum height), each through the spec
initialiser and the builder; ragged last row; empty grid; single column; placement rules; spans
and overrides; per-axis stretch; right-to-left; nested grids; a grid grown by flex inside a
`Column`; equality with the equivalent nest of stacks; concurrent measurement.
`GridLayoutSpecPropertyTests`: 600 random grids against a reference written separately from the
documentation (occupancy-matrix placement, the leaf measuring rule spelled out per axis).
`GridLayoutSnapshotTests`: frame-tree fixtures (a form, a photo grid, a badged photo) in the style
of the translated snapshot suites. `LayersLayoutSpecTests` covers `Layers(alignment:)` the same
way (nine positions, per-axis stretch, too small, empty, the difference from `Layers {}`).

### Using it from a node

There are four forms. All of them end in `layoutSpecThatFits(_:)` or `layoutSpecBlock`, so
measurement stays off the main thread, cached and asynchronous, and layout transitions and
automatic subnode management work unchanged.

```swift
// 1. Annotate the override. No protocol, no macro, and the size range is in scope.
@LayoutBuilder
nonisolated override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
    if sizeRange.max.width > 600 { Row { title; subtitle } } else { Column { title; subtitle } }
}

// 2. HasLayoutBody: QuickLayout's HasBody, without a macro.
final class Cell: CellNode, HasLayoutBody {
    nonisolated var body: LayoutBody { Row { icon; title } }
    nonisolated override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? { bodyContainer }
}

// 3. No subclass.
node.set { node, sizeRange in Row { label.flex(shrink: 1); Space(); chevron } }

// 4. A whole screen.
let controller = NodeViewController { _, _ in Column(spacing: 16) { title; button }.padding(length: 24).centered() }
```

`LayoutBody` is `any LayoutElement`. It is not called `Layout` because `Layout` is already Kime's
name for a computed layout.

---

## 2. Feed cell: before and after

The benchmark cell, `Benchmarks/KimeBench/KimeFeedCell.swift`, today:

```swift
final class KimeFeedCell: CellNode {
    nonisolated let avatar = ImageNode()
    nonisolated let name = TextNode()
    nonisolated let time = TextNode()
    nonisolated let body = TextNode()
    nonisolated let photo = ImageNode()

    nonisolated init(item: FeedItem) {
        super.init()
        managesSubnodes = true
        avatar.image = item.avatar
        avatar.style.preferredSize = BenchConfig.avatarSize
        name.attributedText = AttributedText(attributedString: item.name)
        name.lineLimit = 1
        name.style.flexShrink = 1
        time.attributedText = AttributedText(attributedString: item.time)
        time.lineLimit = 1
        body.attributedText = AttributedText(attributedString: item.body)
        body.lineLimit = BenchConfig.bodyMaximumLines
        photo.image = item.photo
    }

    nonisolated override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
        let header = StackLayout(direction: .horizontal, spacing: 8, justifyContent: .spaceBetween,
                                 alignItems: .center, children: [name, time])
        let content = StackLayout(direction: .vertical, spacing: 4, children: [
            header, body, RatioLayout(ratio: BenchConfig.photoRatio, child: photo),
        ])
        content.style.flexGrow = 1
        content.style.flexShrink = 1
        let row = StackLayout(direction: .horizontal, spacing: 10, alignItems: .start, children: [avatar, content])
        return InsetLayout(insets: LayoutInsets(all: BenchConfig.cellInset), child: row)
    }
}
```

With the builder and the conveniences, in the main package:

```swift
final class KimeFeedCell: CellNode, HasLayoutBody {
    let avatar: ImageNode
    let name: TextNode
    let time: TextNode
    let bodyText: TextNode
    let photo: ImageNode

    nonisolated init(item: FeedItem) {
        avatar = ImageNode(image: item.avatar)
        name = TextNode(attributedText: AttributedText(attributedString: item.name), lineLimit: 1)
        time = TextNode(attributedText: AttributedText(attributedString: item.time), lineLimit: 1)
        bodyText = TextNode(attributedText: AttributedText(attributedString: item.body), lineLimit: BenchConfig.bodyMaximumLines)
        photo = ImageNode(image: item.photo)
        super.init()
        managesSubnodes = true
    }

    nonisolated var body: LayoutBody {
        Row(alignment: .top, spacing: 10) {
            avatar.frame(size: BenchConfig.avatarSize)
            Column(alignment: .stretch, spacing: 4) {
                Row(spacing: 8, justify: .spaceBetween) { name.flex(shrink: 1); time }
                bodyText
                photo.ratio(heightOverWidth: BenchConfig.photoRatio)
            }
            .flex(grow: 1)
            .flex(shrink: 1)
        }
        .padding(length: BenchConfig.cellInset)
    }

    nonisolated override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
        bodyContainer
    }
}
```

With `@NodeLayout` (Integrations/KimeMacros):

```swift
@NodeLayout
final class KimeFeedCell: CellNode {
    let avatar: ImageNode
    let name: TextNode
    let time: TextNode
    let bodyText: TextNode
    let photo: ImageNode

    nonisolated init(item: FeedItem) {
        avatar = ImageNode(image: item.avatar)
        name = TextNode(attributedText: AttributedText(attributedString: item.name), lineLimit: 1)
        time = TextNode(attributedText: AttributedText(attributedString: item.time), lineLimit: 1)
        bodyText = TextNode(attributedText: AttributedText(attributedString: item.body), lineLimit: BenchConfig.bodyMaximumLines)
        photo = ImageNode(image: item.photo)
        super.init()
    }

    nonisolated var body: LayoutBody {
        Row(alignment: .top, spacing: 10) {
            avatar.frame(size: BenchConfig.avatarSize)
            Column(alignment: .stretch, spacing: 4) {
                Row(spacing: 8, justify: .spaceBetween) { name.flex(shrink: 1); time }
                bodyText
                photo.ratio(heightOverWidth: BenchConfig.photoRatio)
            }
            .flex(grow: 1)
            .flex(shrink: 1)
        }
        .padding(length: BenchConfig.cellInset)
    }
}
```

The `body` subnode becomes `bodyText`, because `body` is now the layout. The builder form of this
tree is the `feedCell` fixture, and it is what the benchmark measures.

## 3. QuickLayout sample and the Kime equivalent

QuickLayout's README:

```swift
import QuickLayout

@QuickLayout
class MyCellView: UIView {
  let titleLabel = UILabel()
  let subtitleLabel = UILabel()

  var body: Layout {
    HStack {
      VStack(alignment: .leading) {
        titleLabel
        Spacer(4)
        subtitleLabel
      }
      Spacer()
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 8)
  }
}
```

Both Kime versions use `Row`, `Column`, and `Space`. With `@NodeLayout`, the compiler
connects the body to the cell’s layout override.

```swift
import Kime
import KimeMacros

@NodeLayout
final class MyCellNode: CellNode {
    let titleLabel = TextNode()
    let subtitleLabel = TextNode()

    nonisolated var body: LayoutBody {
        Row {
            Column(alignment: .leading) {
                titleLabel
                Space(4)
                subtitleLabel
            }
            Space()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }
}
```

Kime without the macro (main package only):

```swift
final class MyCellNode: CellNode, HasLayoutBody {
    let titleLabel = TextNode()
    let subtitleLabel = TextNode()

    nonisolated override init() {
        super.init()
        automaticallyManagesSubnodes = true
    }

    nonisolated var body: LayoutBody {
        Row {
            Column(alignment: .leading) {
                titleLabel
                Space(4)
                subtitleLabel
            }
            Space()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    nonisolated override func layoutSpecThatFits(_ constrainedSize: SizeRange) -> (any LayoutContainer)? {
        bodyLayoutSpec
    }
}
```

Unlike QuickLayout, the node version measures and lays out off the main thread, in the
background, before the cell appears.

---

## 4. Diffable data sources

### API

```swift
let dataSource = CollectionDiffableDataSource<Section, Post.ID>(collectionNode: collectionNode) { node, indexPath, id in
    let post = store[id]                     // main actor
    return { PostCellNode(post: post) }      // the cell factory runs off the main actor
}
dataSource.supplementaryProvider = { node, kind, indexPath in { HeaderNode() } }
dataSource.nodeModelProvider = { id in store[id] }   // enables in-place reconfigure

var snapshot = ListSnapshot<Section, Post.ID>()
snapshot.append(sections: [.main])
snapshot.append(items: ids)
await dataSource.apply(snapshot: snapshot)             // returns when it is on screen

var next = dataSource.snapshot()
next.reconfigure(items: [likedID])
next.delete(items: [removedID])
await dataSource.apply(snapshot: next, animatingDifferences: true)
```

`TableDiffableDataSource` is the same for `TableNode`. Both also provide
`apply(snapshot:animatingDifferences:completion:)`, `applyUsingReloadData(snapshot:)`,
`itemIdentifier(indexPath:)`, `indexPath(item:)`, `sectionIdentifier(index:)`, `index(section:)`, and an
`apply(diffableSnapshot:)` overload that takes UIKit's `NSDiffableDataSourceSnapshot`. Both classes are `open`.
Like UIKit's, they are held weakly by the node, so keep a strong reference.

### Kime's own snapshot, with UIKit conversion

**Decision: Kime has its own `ListSnapshot<SectionID, ItemID>` in KimeData, and converts to and
from `NSDiffableDataSourceSnapshot` (`ListSnapshot(uikitSnapshot)`,
`snapshot.diffableDataSourceSnapshot`).** The reasons:

- **Sendable and checked.** `NSDiffableDataSourceSnapshot` is `Sendable` only through UIKit's
  annotations. `ListSnapshot` is a plain struct, checked by the compiler, that can be built in an
  actor (as `FeedStore.snapshot()` does in the client file) and diffed off the main actor.
- **UIKit-free.** It lives in KimeData, so it and its diff are tested on the macOS host, with the
  brute-force tests and the exit tests described below.
- **The diff is ours.** The data source needs a `HierarchyChangeSet`. UIKit computes its diff
  internally and does not expose it, so a UIKit snapshot would have to be diffed by Kime anyway.

The method names are UIKit's (`appendSections`, `appendItems(_:toSection:)`,
`insertItems(_:beforeItem:)`, `moveItem(_:afterItem:)`, `reloadItems`, `reconfigureItems`,
`reloadSections`, `indexOfItem`, …), so porting code means changing a type name. A duplicate
identifier is a precondition failure, as in UIKit. `ListSnapshot(validating:)` throws instead,
for data from outside the app.

### Semantics

- **Diff.** `ListSnapshot.difference(to:)` is O(n) when items keep their relative order, and
  O(n + k log k) otherwise. It uses hash maps for identity and a longest increasing subsequence
  for the fewest moves, at section level and item level. Sections whose items are unchanged and
  unmarked are skipped in O(1) per section (after an array comparison). In a changed section the
  items equal at the start and at the end are matched by comparison and only the middle is hashed,
  so a first load, an append, a prepend or pagination hashes nothing; the update is the same as
  the general algorithm's (`ListSnapshotDiffEquivalenceTests`). The keyed diff of flat
  arrays is also available as `Collection.differenceOfUniqueElements(to:)` in KimeData, next to
  the existing LCS-based `ArrayDiffing`.
- **One batch per apply.** The update is submitted as one batch through the list's own
  `performBatch`. The data source switches to the new snapshot inside the batch, so the
  validation (`HierarchyChangeSet`) sees the old counts before and the new counts after. The
  update never reports item changes inside sections that are inserted, deleted, moved or
  reloaded. Moves (item and section) are submitted as a delete plus an insert, which is how Kime's
  data controller represents them anyway.
- **Coalescing.** Applies are queued, and the newest snapshot wins. While a batch is in flight or
  a large snapshot is being diffed, newer snapshots replace older pending ones. If a newer
  snapshot arrives while a diff is running, the result is discarded and the newer one is diffed
  instead, at most once in a row, so a stream of applies cannot starve the list. A caller of
  `apply` resumes when its snapshot or a newer one is on screen, meaning after UIKit's batch
  completion. Cancelling the calling task resumes it early, and the snapshot still applies.
- **Off-main diffing.** Snapshots with more than 10,000 items (old plus new) are diffed in a
  `@concurrent` function. Smaller ones are diffed inline: on the device that costs at most about
  0.9 ms (a full shuffle of 5,000 items with a custom identifier type), and much less for the
  common updates, which is cheaper than the latency of the hop.
- **Moves keep their nodes.** Before submitting, the data source keeps the allocated node of
  every moved item and hands it back from `nodeBlockForItemAt`. A moved cell is not rebuilt or
  re-measured, and keeps its state.
- **`reloadItems` recreates** the item's node: a delete and an insert at the same place.
- **`reconfigureItems` updates in place** through the existing node-model path. The item is
  submitted as a reload, and the data controller offers `nodeModelProvider(id)` to the existing
  node via `CellNode.canUpdate(toNodeModel:)`. It keeps the node if the node accepts the model,
  and otherwise calls the cell provider. Without a `nodeModelProvider`, reconfiguring behaves like
  reloading. A reconfigured item that also moves goes through the same `canUpdate` check.
- **Before the first load,** `apply` just records the snapshot (the first load reads it) and
  returns.
- **Invalid updates** would mean a bug in the diff, or edits made behind the data source's back.
  They are reported to the node's `invalidUpdateHandler` (or as a non-fatal assertion), and then
  the data is reloaded. The tests check that the handler is never called.

### List screen: before and after

Before, with a hand-maintained model and index paths:

```swift
final class FeedViewController: NodeViewController<CollectionNode>, CollectionDataSource {
    private var posts: [FeedPost] = []

    func itemCount(collection: CollectionNode, section: Int) -> Int { posts.count }
    func cellFactory(collection: CollectionNode, indexPath: IndexPath) -> CellFactory? {
        let post = posts[indexPath.item]
        return { FeedCellNode(post: post) }
    }

    func show(_ newPosts: [FeedPost]) async throws {
        // Work out the index paths by hand, and keep `posts` and the batch consistent.
        let old = posts
        let diff = old.map(\.id).difference(target: newPosts.map(\.id))      // O(mn) LCS, no moves
        _ = try await node.performBatchUpdates {
            posts = newPosts
            node.delete(items: diff.deletions.map { IndexPath(item: $0, section: 0) })
            node.insert(items: diff.insertions.map { IndexPath(item: $0, section: 0) })
        }
    }
}
```

After (`ModernFeedViewController` in the client file is the complete version):

```swift
final class FeedViewController: NodeViewController<CollectionNode> {
    private var posts: [FeedPost.ID: FeedPost] = [:]
    private var dataSource: CollectionDiffableDataSource<FeedSection, FeedPost.ID>!

    init() {
        super.init(node: CollectionNode(layout: UICollectionViewFlowLayout()))
        dataSource = CollectionDiffableDataSource(collectionNode: node) { [unowned self] _, _, id in
            let post = posts[id]!
            return { FeedCellNode(post: post) }
        }
        dataSource.nodeModelProvider = { [unowned self] id in posts[id] }
    }

    func show(_ newPosts: [FeedPost]) async {
        for post in newPosts { posts[post.id] = post }
        var snapshot = ListSnapshot<FeedSection, FeedPost.ID>()
        snapshot.append(sections: [.recent])
        snapshot.append(items: newPosts.map(\.id))
        await dataSource.apply(snapshot: snapshot)        // inserts, deletes and moves worked out for you
    }

    func like(_ id: FeedPost.ID) async {
        posts[id] = posts[id]?.liked()
        var snapshot = dataSource.snapshot()
        snapshot.reconfigure(items: [id])                 // the cell node updates in place
        await dataSource.apply(snapshot: snapshot)
    }
}
```

### Tests

- `ListSnapshotTests` (host): mutators and queries, duplicate rejection by the validating
  initialiser, duplicate *traps* (exit tests: `appendItems([1, 1])`, the same item in two
  sections, a duplicate section), and the keyed diff and LIS.
- `ListSnapshotDiffTests` (host): 8 × 400 randomised edits (moves within and across sections,
  section moves, inserts and deletes, new sections that take items from others, reload,
  reconfigure and section-reload marks), plus 200 unrelated snapshot pairs. Each update is
  checked against an independent model. The model replays the deletes and inserts and compares
  the survivors, checks that moves keep identity, that every surviving and unreloaded item whose
  cell is deleted is reported as a move, that reloads never keep a cell, that reconfigures happen
  exactly for surviving marked items, and that in-section moves are minimal (O(n²) LIS). The
  update is also validated by `HierarchyChangeSet.markCompleted`, the same validation the lists
  run.
- `CollectionDiffableDataSourceTests` / `TableDiffableDataSourceTests` (simulator, real nodes in
  a window):
  - random edit sequences, animated and not, compared after each apply with UIKit's own
    `numberOfSections`/`numberOfItems(inSection:)` and with the cell node at every index path;
  - node identity across moves, reloads and reconfigures (accepted and declined);
  - eight back-to-back applies: they are coalesced into fewer batches, every caller resumes with
    its snapshot or a newer one on screen, and the final state is the newest;
  - a 5,000-item snapshot (off-main diff) and a shuffle of it;
  - apply before the first load, `applySnapshotUsingReloadData`, and UIKit snapshot conversion.

  All of them install an `invalidUpdateHandler` and check that it is never called.

---

## 5. Macros

### Kept: `@NodeLayout`

It lives in `Integrations/KimeMacros`, a separate package modelled on KimeNuke: it depends on Kime
at `../..` and on swift-syntax, and is not in the main `Package.swift`. Attached to a node subclass
with a `body`, it:

1. adds `@LayoutBuilder` to `body` if it is missing;
2. generates `layoutSpecThatFits(_:)` returning `LayoutBuilder.layoutSpec(for: body)`, with the
   class's access level (`open`/`public`/internal);
3. turns on `automaticallyManagesSubnodes`. If the class declares no initialiser, the macro
   generates `nonisolated override init()`. Otherwise it attaches a body macro to each declared
   initialiser that inserts `self.automaticallyManagesSubnodes = true` right after
   `super.init(…)` (QuickLayout's injection technique). An initialiser that relies on the implicit
   `super.init()` gets it spelled out at the end, and a convenience initialiser is left alone.

**Off-main `body` on `@MainActor` nodes.** Every member of a node subclass is main-actor isolated
unless marked otherwise, but `layoutSpecThatFits(_:)` runs off the main thread. The macro handles
both spellings:

- `nonisolated var body` (or `nonisolated func body(_:)`): the generated method calls it.
- `var body` (the QuickLayout spelling): the macro copies the getter's statements into
  `nonisolated private func _nodeLayoutBody(_:)` and calls that. The original `body` stays, and
  can still be used from main-actor code. The copy is type-checked as nonisolated, so anything in
  `body` that needs the main actor is a compile error at the macro expansion. This is the actual
  rule (layout runs off main), enforced by the compiler.

**What you still write:** the attribute; `var body: LayoutBody { … }`; your subnodes as `let`s,
which is what makes them readable off main (QuickLayout uses `let`s too); and initialisers only
when you have stored properties to set. You no longer write `layoutSpecThatFits`,
`automaticallyManagesSubnodes = true`, or `@LayoutBuilder`. To depend on the constrained size,
declare `func body(_ constrainedSize: SizeRange) -> LayoutBody`. A property cannot take a
parameter, and QuickLayout has no equivalent because it measures on main. Writing your own
`layoutSpecThatFits` in a `@NodeLayout` class is an error with a clear message.

**Tests:** expansion tests for the property and function forms, isolated and nonisolated, with
and without initialisers, delegating initialisers, access levels, and the three diagnostics. They
run on the iOS simulator: the macro logic is a plain library target, and the plug-in only
forwards to it. Usage tests compile real `@NodeLayout` nodes and lay them out on and off the main
actor, checking sizes, frames and that the subnodes are managed. `scripts/verify-integrations.sh`
now builds the package for iOS and tvOS and runs both test targets.

Both `HasLayoutBody` and `@NodeLayout` accept `nonisolated var body: LayoutBody`. The
hand-written cell returns `bodyLayoutSpec` from its layout override and enables automatic
subnode management. The macro generates those two steps. [Compare the reading-list cells](ReadingList.md#connect-the-shared-layout-to-a-cell)

The separate macro package brings in SwiftSyntax only for targets that use it. The integration guide
covers installation, adaptive bodies, initializer expansion, and actor isolation. [Using KimeMacros](../Integrations/KimeMacros/README.md)

### Rejected

- **`@NodeState` (a property wrapper or macro for lock-protected node state).** It would generate
  a `Mutex` peer and accessors so that state can be read from `body` off main. Accessor macros
  cannot add `nonisolated` to the property they expand, so you would still write `nonisolated`,
  and initial values need init accessors that interact badly with the `super.init` ordering of
  node initialisers. The saving is one `Mutex` declaration, and it hides a lock that is better
  visible. Rejected.
- **A freestanding attributed-text macro** (`#text("Hello", .headline)`). `AttributedText`
  initialisers with font and colour arguments, string literals and `+` do the same work without a
  compiler plug-in (section 6). Rejected.
- **A cell-provider macro** (generating a `CollectionDataSource` from an enum of cell kinds). The
  diffable data source's closure already does this in a few lines. Rejected.

---

## 6. Smaller conveniences

Implemented (new files only):

- `AttributedText`: `ExpressibleByStringLiteral` / `ExpressibleByStringInterpolation`
  (`node.attributedText = "Hi \(name)"`); `AttributedText(string: "Title", font:color:alignment:lineBreakMode:)`;
  `AttributedText(swiftAttributedString:)` and `.swiftAttributedString`, converted with
  the UIKit scope; and `+` to concatenate.
- `TextNode(text: "Body", font:color:alignment:lineLimit:)`,
  `TextNode(attributedText:lineLimit:)`, `TextNode(swiftAttributedString:)`, and
  `textNode.set(text:font:color:)`.
- `ImageNode(image:)`.
- `ButtonNode(title:font:color:action:)` and `ControlNode.onTap { }`, typed to the sender's
  closure (`.touchUpInside`, or `.primaryActionTriggered` on tvOS).
- `NodeViewController { node, sizeRange in … }`: a screen from a layout closure, with
  subnodes managed automatically.
- `Node.set { … }`, a `@LayoutBuilder` `layoutProvider`.

Proposed (not implemented):

- **Typed `onTap` on every control subclass** (`(ButtonNode) -> Void` without a cast). This needs
  a generic helper or a `Self`-typed requirement on `ControlNode`, which is an existing type that
  other work is changing.
- **Trailing-closure initialisers for nodes that configure themselves** (`DisplayNode { node in … }`).
  This needs `required init()` across the node hierarchy, which would change existing public API.
- **`NodeViewController` presentation helpers** (`present(node:)`, `push(node:)`). These are small,
  but naming them belongs with the KimeControllers owners.
- **`TextNode` Dynamic Type re-styling** from a text style (`TextNode(style: .body)` that updates
  when the content size category changes). This needs a hook into trait propagation in
  `DisplayNode`, whose files other agents are editing right now.

---

## 7. Performance

All on the macOS host, release build, under heavy machine load (load average 27 to 100). The
comparisons alternate the two sides to cancel drift.

**Layout builder, feed cell, build plus layout** (`LayoutBuilderBenchmarkTests`, 31 alternating
trials of 20k iterations, medians; assertion: within 2%):

| Run | Hand-written | Builder | Difference |
|---|---|---|---|
| 1 | | | +0.74% |
| 2 | | | +1.71% |
| 3 | | | +1.80% |
| 4 | 4173 ns | 4239 ns | +1.59% |
| A/A (hand-written against itself) | | | +0.55% |
| 5 (after the renames, load average 10 to 50) | 4174 ns | 4189 ns | +0.35% |

The difference is at the noise floor of this machine. **Construction only** (building the spec
tree, no layout): builder 659 ns against hand-written 671 ns (run 5). The builder's array-literal blocks
avoid some intermediate arrays that the hand-written code creates, so it is slightly faster. The
spec trees and computed frames are identical (`LayoutBuilderTests`).

**Grid against the equivalent nest of stacks** (`LayoutBuilderBenchmarkTests.gridMatchesStackNest`,
build plus layout, 12 cells in three equal columns at 375 points with 6-point spacing; the stack
nest is a vertical stack of horizontal stacks whose cells have flexBasis 0 and flexGrow 1; both
give the same frames, checked by `GridLayoutSpecTests.gridMatchesTheEquivalentStackNest`):

| Stack nest | `GridLayout` | Difference |
|---|---|---|
| 15,413 ns | 3,669 ns | −76% (4.2× faster) |

The grid measures each cell once (twice only for vertically stretched cells) and has no flexbox
resolution; the stack nest runs flexbox once per row plus once for the column. The assertion is
only that the grid is not slower by more than 2%.

Run it with:
`KIME_PURE=1 KIME_LAYOUT_BENCH=1 swift test -c release --scratch-path .build-release --filter LayoutBuilderBenchmarkTests`.

**Snapshot diff** (`ListSnapshotDiffBenchmarkTests`, `ListSnapshot<Int, Int>` in 10 sections,
medians of 15; before the performance pass in brackets):

| Items | Unchanged | Append 100 | Delete 10% (every section) | Reconfigure 2% | Cross-section moves (2 / 11 / 104) | Full shuffle |
|---|---|---|---|---|---|---|
| 1,000 | 0.8 µs (5) | 2.9 µs (85) | 25 µs (500) | 10 µs (560) | 9 µs (110) | 0.11 ms (1.5) |
| 10,000 | 0.8 µs (4) | 3.4 µs (550) | 0.31 ms (5.2) | 0.11 ms (5.5) | 50 µs (1,100) | 1.3 ms (15) |
| 100,000 | 0.8 µs (4) | 5.3 µs (7,000) | 2.8 ms (64) | 1.8 ms (71) | 0.65 ms (12) | 15 ms (180) |

Time grows linearly in the items that change position; items kept at the ends of a section cost a
comparison each, and unchanged sections almost nothing. The item-level work runs in code
specialised for `Int`, `String`, `UUID` and `ObjectIdentifier` identifiers even when called from
the data sources' generic code (an O(1) type check per diff); other identifier types run generic
code, about 2.5 times slower per hashed item (still several times faster than before). On the
device (iPhone Air, called from the data source's queue), a first load of 1,000 items costs 13 µs,
the mixed update of the `testCollectionDiffableUpdate` scenario (100 deletes, 100 inserts, 100
moves in 1,000) 51 µs, and a shuffle of 10,000 items 1.1 ms. Anything above 10,000 items (old plus
new) is diffed off the main actor. `scenarioShapes()` and `building()` in the same suite time
those shapes from generic code per identifier type, and `appendItems`. Details:
`Docs/Porting/perf/diffable.md`. Run it with:
`KIME_PURE=1 KIME_DIFF_BENCH=1 swift test -c release --scratch-path .build-release --filter ListSnapshotDiffBenchmarkTests`.

---|---|---|---|---|---|---|
| 1,000 | 5 µs | 85 µs | 0.5 ms | 0.56 ms | 0.11 ms | 1.5 ms |
| 10,000 | 4 µs | 0.55 ms | 5.2 ms | 5.5 ms | 1.1 ms | 15 ms |
| 100,000 | 4 µs | 7 ms | 64 ms | 71 ms | 12 ms | 180 ms |

Time grows linearly; even the worst case, a full shuffle, stays linear in practice. Sections that
do not change cost almost nothing. The per-item cost in changed sections (about 0.5 µs) comes from
generic hashing of the identifier type across the module boundary. Anything above 2,000 items is
diffed off the main actor, so the only main-actor cost of a large apply is the batch itself. Run
it with:
`KIME_PURE=1 KIME_DIFF_BENCH=1 swift test -c release --scratch-path .build-release --filter ListSnapshotDiffBenchmarkTests`.

---

## 8. Decisions and alternatives

- **Builder output is the spec tree itself**, not a separate description that is converted later
  (QuickLayout's approach). That gives zero conversion cost and full interoperability: a builder
  layout can contain hand-written specs and the other way round. The cost is that modifiers
  mutate `style` in place, so applying `.flexGrow` to a node shared between two layouts affects
  both. This is the same behaviour as hand-written code.
- **Fixed-arity `buildBlock` instead of `buildPartialBlock`.** `buildPartialBlock` was 2–4%
  slower on the feed cell, because each statement builds an intermediate array. Fixed arities up
  to 10, plus a variadic fallback, make a block one array literal.
- **Names of Kime's own** (`Row`, `Column`, `Layers`, `Space`, `FlowRow`, `GridLayout`) rather
  than SwiftUI's, so that the builder can be used in files that import SwiftUI, enforced by a
  compile-time check (section 1, [Naming](#naming)).
- **`Layers {}` stays `WrapperLayout`**, top-left, unchanged from the first version;
  `Layers(alignment:)` is a new spec, `LayersLayout`, that measures each child from zero and
  aligns it within the largest. `LayersLayout`'s own initialiser defaults to `.center`; only
  the builder's no-argument form keeps the old behaviour.
- **A grid spec rather than a builder over stacks.** A nest of stacks cannot align cells across
  rows when columns size to content, cannot span, and is four times slower (section 7).
- **Stack alignment default `.center`** for QuickLayout and SwiftUI parity. The alternative,
  `StackLayout`'s `.stretch`, is still available via `Stack(…)` or `alignment: .stretch`.
- **Kime's own snapshot type** (see section 4), with UIKit conversion.
- **Moves as delete plus insert with node reuse**, rather than adding real move support to the
  data controller. The data controller already decomposes moves, and changing it is not additive.
  Reusing the node gives the main benefit: no rebuild or re-measure, and state is preserved.
- **Reconfigure via the existing `canUpdate(toNodeModel:)` path**, not a new protocol.

## 9. Open proposals

Built since the first version: the grid (`GridLayout`), `Layers(alignment:)`
(`LayersLayout`) and the builder versions of the LayoutSpecExamples screens (in the app, next
to the hand-written ones). Still open:

- **Right-to-left mirroring** for `Row`, `Column`, `FlowRow` and `GridLayout` (and
  `LayoutAlignment.leading` meaning the trailing edge). The engine's stacks are physical, as in
  Texture; mirroring would need a layout direction in `SizeRange` or the trait collection reaching
  the spec, which is engine work.
- **Grid row spans, content-sized column tracks under a bounded width (`.auto`), and row tracks.**
  Left out to keep the grid's measuring rule single-pass.
- **`.layoutPriority`**, if a flexbox meaning is agreed (for example, priority → flexShrink
  inverse), documented as different from SwiftUI.
- **Diff specialisation.** Making the diff `@inlinable` would let it specialise for the app's
  identifier type, roughly halving the per-item cost. This needs `@usableFromInline` storage in
  `ListSnapshot`.
- **Interactive reordering on the diffable data sources** (UIKit's `reorderingHandlers`).
- **Section snapshots** (UIKit's `NSDiffableDataSourceSectionSnapshot`, for outlines).
