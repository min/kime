import Kime
import UIKit

// Row and Column center children on the cross axis. Use .stretch to match the stack specs
// that let their children fill that axis.

extension HeaderWithRightAndLeftItems {
    @LayoutBuilder nonisolated func headerLayoutBody(_ constrainedSize: SizeRange) -> any LayoutContainer {
        Row(alignment: .center, spacing: 40) {
            Column(alignment: .stretch) {
                userNameNode
                if postLocationNode.attributedText != nil {
                    postLocationNode
                }
            }
            .flex(shrink: 1)
            .flex(grow: 1)
            postTimeNode
        }
        .padding(edges: .horizontal, length: 10)
    }
}

extension PhotoWithInsetTextOverlay {
    @LayoutBuilder nonisolated func insetTextOverlayLayoutBody(_ constrainedSize: SizeRange) -> any LayoutContainer {
        let photoDimension = constrainedSize.max.width / 4
        photoNode
            .frame(size: CGSize(width: photoDimension, height: photoDimension))
            .overlay {
                // An infinite inset makes that side unbounded: the text sits at the bottom.
                titleNode.padding(insets: LayoutInsets(top: .infinity, left: 12, bottom: 12, right: 12))
            }
    }
}

extension PhotoWithOutsetIconOverlay {
    @LayoutBuilder nonisolated func outsetIconOverlayLayoutBody(_ constrainedSize: SizeRange) -> any LayoutContainer {
        AbsoluteLayout(sizing: .sizeToFit) {
            photoNode.frame(size: CGSize(width: 150, height: 150)).position(x: 40 / 2, y: 40 / 2)
            iconNode.frame(size: CGSize(width: 40, height: 40)).position(x: 150, y: 0)
        }
    }
}

extension FlexibleSeparatorSurroundingContent {
    @LayoutBuilder nonisolated func flexibleSeparatorLayoutBody(_ constrainedSize: SizeRange) -> any LayoutContainer {
        Column(alignment: .stretch, spacing: 20, justify: .center) {
            topSeparator.flex(grow: 1)
            textNode.alignSelf(alignment: .center)
            bottomSeparator.flex(grow: 1)
        }
        .padding(edges: .vertical, length: 60)
    }
}

extension CornerLayoutSample {
    @LayoutBuilder nonisolated func cornerLayoutBody(_ constrainedSize: SizeRange) -> any LayoutContainer {
        Column(alignment: .stretch, spacing: 40) {
            photoNode1.corner(location: .topRight, offset: CGPoint(x: -3, y: 3)) { dotNode }
            photoNode2.corner(location: .topRight) {
                badgeTextNode.background { badgeImageNode }
            }
            photoNode.frame(size: ImageSize.avatar).corner(location: .topRight) {
                iconNode.frame(size: ImageSize.icon)
            }
        }
    }
}

extension UserProfileSample {
    @LayoutBuilder nonisolated func userProfileLayoutBody(_ constrainedSize: SizeRange) -> any LayoutContainer {
        Row(alignment: .stretch, spacing: 10) {
            avatarNode.corner(location: .bottomRight, offset: CGPoint(x: -6, y: -6)) { badgeNode }
            // Let the text truncate instead of overflowing.
            Column(alignment: .stretch, justify: .spaceAround) {
                usernameNode.flex(shrink: 1)
                subtitleNode.flex(shrink: 1)
            }
            .flex(shrink: 1)
        }
        .flex(shrink: 1)
        .padding(insets: LayoutInsets(top: 120, left: 20, bottom: .infinity, right: 20))
    }
}
