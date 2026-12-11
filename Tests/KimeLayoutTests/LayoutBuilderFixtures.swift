import CoreGraphics
import KimeLayout
import KimeTestSupport

// The twelve layout fixtures used to check that the layout builder produces exactly the spec tree a
// hand-written `layoutSpecThatFits` returns. Fixtures 1–6 are the six screens of
// Examples/LayoutContainerExamples (TestNode leaves stand in for the text and image nodes), 7 is the
// benchmark feed cell (Benchmarks/KimeBench/KimeFeedCell.swift), 8–10 cover the specs and
// builder features the examples do not use (center, relative, background, flow, spaces, Layers,
// control flow), and 11–12 the grid and aligned layers.

/// Leaves by name, created on first use with a fixed size, so that the hand-written and the DSL
/// tree of a fixture each get a fresh, identical set of leaves.
final class LeafBag {
    private var leaves: [String: TestNode] = [:]
    private let sizes: [String: CGSize]

    init(sizes: [String: CGSize]) {
        self.sizes = sizes
    }

    subscript(_ name: String) -> TestNode {
        if let leaf = leaves[name] {
            return leaf
        }
        let leaf = TestNode(.red, size: sizes[name] ?? CGSize(width: 40, height: 20), name: name)
        leaves[name] = leaf
        return leaf
    }
}

struct LayoutBuilderFixture: Sendable {
    let name: String
    let constrainedSize: SizeRange
    let sizes: [String: CGSize]
    let handWritten: @Sendable (LeafBag, SizeRange) -> any LayoutContainer
    let builder: @Sendable (LeafBag, SizeRange) -> any LayoutContainer
}

private let screen = SizeRange(min: CGSize(width: 375, height: 0), max: CGSize(width: 375, height: 812))

enum LayoutBuilderFixtures {
    static let all: [LayoutBuilderFixture] = [
        header, insetTextOverlay, outsetIconOverlay, flexibleSeparator, corner, userProfile,
        feedCell, card, tagFlow, toolbar, settingsGrid, badgedThumbnails,
    ]

    /// 1. HeaderWithRightAndLeftItems
    static let header = LayoutBuilderFixture(
        name: "header", constrainedSize: screen,
        sizes: [
            "user": CGSize(width: 160, height: 24),
            "location": CGSize(width: 260, height: 24),
            "time": CGSize(width: 36, height: 24),
        ],
        handWritten: { n, _ in
            let nameLocationStack = StackLayout.vertical()
            nameLocationStack.style.flexShrink = 1
            nameLocationStack.style.flexGrow = 1
            nameLocationStack.children = [n["user"], n["location"]]
            let headerStackSpec = StackLayout(
                direction: .horizontal, spacing: 40, justifyContent: .start, alignItems: .center,
                children: [nameLocationStack, n["time"]]
            )
            return InsetLayout(insets: LayoutInsets(top: 0, left: 10, bottom: 0, right: 10), child: headerStackSpec)
        },
        builder: { n, _ in
            let hasLocation = true
            return Row(alignment: .center, spacing: 40) {
                Column(alignment: .stretch) {
                    n["user"]
                    if hasLocation {
                        n["location"]
                    }
                }
                .flex(shrink: 1)
                .flex(grow: 1)
                n["time"]
            }
            .padding(edges: .horizontal, length: 10)
        }
    )

    /// 2. PhotoWithInsetTextOverlay
    static let insetTextOverlay = LayoutBuilderFixture(
        name: "insetTextOverlay", constrainedSize: screen,
        sizes: ["title": CGSize(width: 120, height: 40)],
        handWritten: { n, constrainedSize in
            let photoDimension = constrainedSize.max.width / 4
            n["photo"].style.preferredSize = CGSize(width: photoDimension, height: photoDimension)
            let insets = LayoutInsets(top: .infinity, left: 12, bottom: 12, right: 12)
            let textInsetSpec = InsetLayout(insets: insets, child: n["title"])
            return OverlayLayout(child: n["photo"], overlay: textInsetSpec)
        },
        builder: { n, constrainedSize in
            let photoDimension = constrainedSize.max.width / 4
            return n["photo"]
                .frame(size: CGSize(width: photoDimension, height: photoDimension))
                .overlay {
                    n["title"].padding(insets: LayoutInsets(top: .infinity, left: 12, bottom: 12, right: 12))
                }
        }
    )

    /// 3. PhotoWithOutsetIconOverlay
    static let outsetIconOverlay = LayoutBuilderFixture(
        name: "outsetIconOverlay", constrainedSize: screen, sizes: [:],
        handWritten: { n, _ in
            n["icon"].style.preferredSize = CGSize(width: 40, height: 40)
            n["icon"].style.layoutPosition = CGPoint(x: 150, y: 0)
            n["photo"].style.preferredSize = CGSize(width: 150, height: 150)
            n["photo"].style.layoutPosition = CGPoint(x: 40 / 2, y: 40 / 2)
            return AbsoluteLayout(sizing: .sizeToFit, children: [n["photo"], n["icon"]])
        },
        builder: { n, _ in
            AbsoluteLayout(sizing: .sizeToFit) {
                n["photo"].frame(size: CGSize(width: 150, height: 150)).position(x: 20, y: 20)
                n["icon"].frame(size: CGSize(width: 40, height: 40)).position(x: 150, y: 0)
            }
        }
    )

    /// 4. FlexibleSeparatorSurroundingContent
    static let flexibleSeparator = LayoutBuilderFixture(
        name: "flexibleSeparator", constrainedSize: screen,
        sizes: [
            "top": CGSize(width: 375, height: 2),
            "bottom": CGSize(width: 375, height: 2),
            "text": CGSize(width: 180, height: 20),
        ],
        handWritten: { n, _ in
            n["top"].style.flexGrow = 1
            n["bottom"].style.flexGrow = 1
            n["text"].style.alignSelf = .center
            let verticalStackSpec = StackLayout.vertical()
            verticalStackSpec.spacing = 20
            verticalStackSpec.justifyContent = .center
            verticalStackSpec.children = [n["top"], n["text"], n["bottom"]]
            return InsetLayout(
                insets: LayoutInsets(top: 60, left: 0, bottom: 60, right: 0),
                child: verticalStackSpec
            )
        },
        builder: { n, _ in
            Column(alignment: .stretch, spacing: 20, justify: .center) {
                n["top"].flex(grow: 1)
                n["text"].alignSelf(alignment: .center)
                n["bottom"].flex(grow: 1)
            }
            .padding(edges: .vertical, length: 60)
        }
    )

    /// 5. CornerLayoutSample
    static let corner = LayoutBuilderFixture(
        name: "corner", constrainedSize: screen,
        sizes: [
            "photo": CGSize(width: 150, height: 150), "photo1": CGSize(width: 100, height: 100), "photo2": CGSize(
                width: 100,
                height: 100
            ),
            "dot": CGSize(width: 26, height: 26), "icon": CGSize(width: 40, height: 40), "badgeText": CGSize(
                width: 50,
                height: 24
            ),
        ],
        handWritten: { n, _ in
            n["photo"].style.preferredSize = CGSize(width: 100, height: 100)
            n["icon"].style.preferredSize = CGSize(width: 26, height: 26)
            let badgeSpec = BackgroundLayout(child: n["badgeText"], background: n["badgeImage"])
            let cornerSpec1 = CornerLayout(child: n["photo1"], corner: n["dot"], location: .topRight)
            let cornerSpec2 = CornerLayout(child: n["photo2"], corner: badgeSpec, location: .topRight)
            let cornerSpec3 = CornerLayout(child: n["photo"], corner: n["icon"], location: .topRight)
            cornerSpec1.offset = CGPoint(x: -3, y: 3)
            let stackSpec = StackLayout.vertical()
            stackSpec.spacing = 40
            stackSpec.children = [cornerSpec1, cornerSpec2, cornerSpec3]
            return stackSpec
        },
        builder: { n, _ in
            Column(alignment: .stretch, spacing: 40) {
                n["photo1"].corner(location: .topRight, offset: CGPoint(x: -3, y: 3)) { n["dot"] }
                n["photo2"].corner(location: .topRight) {
                    n["badgeText"].background { n["badgeImage"] }
                }
                n["photo"].frame(size: CGSize(width: 100, height: 100)).corner(location: .topRight) {
                    n["icon"].frame(size: CGSize(width: 26, height: 26))
                }
            }
        }
    )

    /// 6. UserProfileSample
    static let userProfile = LayoutBuilderFixture(
        name: "userProfile", constrainedSize: screen,
        sizes: [
            "avatar": CGSize(width: 44, height: 44), "badge": CGSize(width: 15, height: 15),
            "username": CGSize(width: 120, height: 22), "subtitle": CGSize(width: 420, height: 18),
        ],
        handWritten: { n, _ in
            let avatarBox = CornerLayout(child: n["avatar"], corner: n["badge"], location: .bottomRight)
            avatarBox.offset = CGPoint(x: -6, y: -6)
            let textBox = StackLayout.vertical()
            textBox.justifyContent = .spaceAround
            textBox.children = [n["username"], n["subtitle"]]
            let profileBox = StackLayout.horizontal()
            profileBox.spacing = 10
            profileBox.children = [avatarBox, textBox]
            let elements: [any LayoutElement] = [n["username"], n["subtitle"], textBox, profileBox]
            for element in elements {
                element.style.flexShrink = 1
            }
            return InsetLayout(
                insets: LayoutInsets(top: 120, left: 20, bottom: .infinity, right: 20),
                child: profileBox
            )
        },
        builder: { n, _ in
            Row(alignment: .stretch, spacing: 10) {
                n["avatar"].corner(location: .bottomRight, offset: CGPoint(x: -6, y: -6)) { n["badge"] }
                Column(alignment: .stretch, justify: .spaceAround) {
                    n["username"].flex(shrink: 1)
                    n["subtitle"].flex(shrink: 1)
                }
                .flex(shrink: 1)
            }
            .flex(shrink: 1)
            .padding(insets: LayoutInsets(top: 120, left: 20, bottom: .infinity, right: 20))
        }
    )

    /// 7. The benchmark feed cell.
    static let feedCellSizes: [String: CGSize] = [
        "avatar": CGSize(width: 44, height: 44), "name": CGSize(width: 140, height: 20),
        "time": CGSize(width: 30, height: 20), "body": CGSize(width: 300, height: 80),
        "photo": CGSize(width: 300, height: 150),
    ]

    static func feedCellHandWritten(_ n: LeafBag) -> any LayoutContainer {
        n["name"].style.flexShrink = 1
        let header = StackLayout(
            direction: .horizontal,
            spacing: 8,
            justifyContent: .spaceBetween,
            alignItems: .center,
            children: [n["name"], n["time"]]
        )
        let content = StackLayout(direction: .vertical, spacing: 4, children: [
            header, n["body"], RatioLayout(ratio: 0.5, child: n["photo"]),
        ])
        content.style.flexGrow = 1
        content.style.flexShrink = 1
        let row = StackLayout(
            direction: .horizontal,
            spacing: 10,
            alignItems: .start,
            children: [n["avatar"], content]
        )
        return InsetLayout(insets: LayoutInsets(all: 12), child: row)
    }

    static func feedCellBuilder(_ n: LeafBag) -> any LayoutContainer {
        Row(alignment: .top, spacing: 10) {
            n["avatar"]
            Column(alignment: .stretch, spacing: 4) {
                Row(spacing: 8, justify: .spaceBetween) {
                    n["name"].flex(shrink: 1)
                    n["time"]
                }
                n["body"]
                n["photo"].ratio(heightOverWidth: 0.5)
            }
            .flex(grow: 1)
            .flex(shrink: 1)
        }
        .padding(length: 12)
    }

    static let feedCell = LayoutBuilderFixture(
        name: "feedCell", constrainedSize: SizeRange(
            min: CGSize(width: 375, height: 0),
            max: CGSize(width: 375, height: CGFloat.infinity)
        ),
        sizes: feedCellSizes,
        handWritten: { n, _ in feedCellHandWritten(n) },
        builder: { n, _ in feedCellBuilder(n) }
    )

    /// 8. A card: center, relative, overlay and background.
    static let card = LayoutBuilderFixture(
        name: "card", constrainedSize: SizeRange(min: .zero, max: CGSize(width: 300, height: 200)),
        sizes: [
            "title": CGSize(width: 120, height: 30),
            "close": CGSize(width: 24, height: 24),
            "cardBackground": CGSize(width: 300, height: 200),
        ],
        handWritten: { n, _ in
            let title = CenterLayout(centeringOptions: .xy, sizingOptions: .minimumY, child: n["title"])
            let close = RelativeLayout(
                horizontalPosition: .end,
                verticalPosition: .start,
                sizingOption: [],
                child: n["close"]
            )
            let content = OverlayLayout(
                child: InsetLayout(insets: LayoutInsets(all: 16), child: title),
                overlay: close
            )
            return BackgroundLayout(child: content, background: n["cardBackground"])
        },
        builder: { n, _ in
            n["title"]
                .centered(options: .xy, sizing: .minimumY)
                .padding(length: 16)
                .overlay { n["close"].aligned(horizontal: .end, vertical: .start) }
                .background { n["cardBackground"] }
        }
    )

    /// 9. A wrapping tag cloud built with a loop.
    static let tagNames = (0..<9).map { "tag\($0)" }

    static let tagFlow = LayoutBuilderFixture(
        name: "tagFlow", constrainedSize: SizeRange(min: .zero, max: CGSize(width: 200, height: CGFloat.infinity)),
        sizes: Dictionary(uniqueKeysWithValues: tagNames.enumerated()
            .map { ($1, CGSize(width: 30 + 7 * $0, height: 22)) }),
        handWritten: { n, _ in
            let tags: [any LayoutElement] = tagNames.map { n[$0] }
            let flow = StackLayout(
                direction: .horizontal, spacing: 6, justifyContent: .start, alignItems: .center,
                flexWrap: .wrap, alignContent: .start, lineSpacing: 6, children: tags
            )
            return InsetLayout(insets: LayoutInsets(all: 8), child: flow)
        },
        builder: { n, _ in
            FlowRow(itemSpacing: 6, lineSpacing: 6) {
                for name in tagNames {
                    n[name]
                }
            }
            .padding(length: 8)
        }
    )

    /// 10. A toolbar: spacers, optionals, switch, Layers and aspect ratio.
    enum Mode: Sendable { case compact, regular }

    static let toolbar = LayoutBuilderFixture(
        name: "toolbar", constrainedSize: SizeRange(
            min: CGSize(width: 320, height: 0),
            max: CGSize(width: 320, height: CGFloat.infinity)
        ),
        sizes: [
            "leading": CGSize(width: 30, height: 30),
            "secondary": CGSize(width: 30, height: 30),
            "trailing": CGSize(width: 44, height: 30),
            "thumb": CGSize(width: 320, height: 100),
            "badge": CGSize(width: 20, height: 20),
        ],
        handWritten: { n, _ in
            let flexible = EmptyLayout()
            flexible.style.flexGrow = 1
            let fixed = EmptyLayout()
            fixed.style.flexBasis = Dimension(points: 8)
            let bar = StackLayout(
                direction: .horizontal, alignItems: .center,
                children: [n["leading"], flexible, n["secondary"], fixed, n["trailing"]]
            )
            let preview = WrapperLayout(elements: [RatioLayout(ratio: 1 / (16.0 / 9.0), child: n["thumb"]), n["badge"]])
            return StackLayout(direction: .vertical, spacing: 4, alignItems: .stretch, children: [bar, preview])
        },
        builder: { n, _ in
            let showsSecondary = true
            let missing: TestNode? = nil
            let mode = Mode.regular
            return Column(alignment: .stretch, spacing: 4) {
                Row {
                    n["leading"]
                    Space()
                    if showsSecondary {
                        n["secondary"]
                    } else {
                        n["never"]
                    }
                    missing
                    Space(length: 8)
                    n["trailing"]
                }
                switch mode {
                case .compact:
                    n["thumb"]
                case .regular:
                    Layers {
                        n["thumb"].aspectRatio(widthOverHeight: 16.0 / 9.0)
                        n["badge"]
                    }
                }
            }
        }
    )

    /// 11. A settings form: explicit rows, a fixed label column, a spanning cell and overrides.
    static let settingsGrid = LayoutBuilderFixture(
        name: "settingsGrid", constrainedSize: screen,
        sizes: [
            "nameLabel": CGSize(width: 60, height: 20), "nameField": CGSize(width: 200, height: 32),
            "mailLabel": CGSize(width: 50, height: 20), "mailField": CGSize(width: 220, height: 32),
            "notes": CGSize(width: 300, height: 80), "save": CGSize(width: 80, height: 44),
        ],
        handWritten: { n, _ in
            n["mailField"].style.gridCell.alignment = .stretch
            n["notes"].style.gridCell.columnSpan = 2
            n["save"].style.gridCell.alignment = .trailing
            let grid = GridLayout(
                columns: [.fixed(points: 80), .flexible()], rowSpacing: 12, columnSpacing: 8, alignment: .leading,
                rows: [[n["nameLabel"], n["nameField"]], [n["mailLabel"], n["mailField"]], [n["notes"]], [n["save"]]]
            )
            return InsetLayout(insets: LayoutInsets(all: 16), child: grid)
        },
        builder: { n, _ in
            GridLayout(
                columns: [.fixed(points: 80), .flexible()],
                rowSpacing: 12,
                columnSpacing: 8,
                alignment: .leading
            ) {
                CellRow { n["nameLabel"]; n["nameField"] }
                CellRow { n["mailLabel"]; n["mailField"].gridCell(alignment: .stretch) }
                CellRow { n["notes"].grid(columnSpan: 2) }
                CellRow { n["save"].gridCell(alignment: .trailing) }
            }
            .padding(length: 16)
        }
    )

    /// 12. A photo grid of badged thumbnails: flat cells with a column count, Layers(alignment:).
    static let thumbnailNames = (0..<5).map { "thumb\($0)" }

    static let badgedThumbnails = LayoutBuilderFixture(
        name: "badgedThumbnails", constrainedSize: screen,
        sizes: Dictionary(uniqueKeysWithValues: thumbnailNames.map { ($0, CGSize(width: 100, height: 100)) }
            + thumbnailNames.map { ("\($0)badge", CGSize(width: 18, height: 18)) }),
        handWritten: { n, _ in
            let cells: [any LayoutElement] = thumbnailNames.map { name in
                LayersLayout(
                    alignment: .bottomTrailing,
                    children: [RatioLayout(ratio: 1, child: n[name]), n["\(name)badge"]]
                )
            }
            return GridLayout(
                columns: [.flexible(), .flexible(), .flexible()], rowSpacing: 4, columnSpacing: 4, alignment: .stretch,
                children: cells
            )
        },
        builder: { n, _ in
            GridLayout(columnCount: 3, spacing: 4, alignment: .stretch) {
                for name in thumbnailNames {
                    Layers(alignment: .bottomTrailing) {
                        n[name].ratio(heightOverWidth: 1)
                        n["\(name)badge"]
                    }
                }
            }
        }
    )
}
