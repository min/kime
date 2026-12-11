import Kime
import UIKit

extension HeaderWithRightAndLeftItems {
    nonisolated func headerLayoutSpec(_ constrainedSize: SizeRange) -> any LayoutContainer {
        let nameLocationStack = StackLayout.vertical()
        nameLocationStack.style.flexShrink = 1
        nameLocationStack.style.flexGrow = 1

        if postLocationNode.attributedText != nil {
            nameLocationStack.children = [userNameNode, postLocationNode]
        } else {
            nameLocationStack.children = [userNameNode]
        }

        let headerStackSpec = StackLayout(
            direction: .horizontal,
            spacing: 40,
            justifyContent: .start,
            alignItems: .center,
            children: [nameLocationStack, postTimeNode]
        )

        return InsetLayout(insets: LayoutInsets(top: 0, left: 10, bottom: 0, right: 10), child: headerStackSpec)
    }
}

extension PhotoWithInsetTextOverlay {
    nonisolated func insetTextOverlayLayoutSpec(_ constrainedSize: SizeRange) -> any LayoutContainer {
        let photoDimension = constrainedSize.max.width / 4
        photoNode.style.preferredSize = CGSize(width: photoDimension, height: photoDimension)

        // An infinite inset makes that side unbounded: the text sits at the bottom.
        let insets = LayoutInsets(top: .infinity, left: 12, bottom: 12, right: 12)
        let textInsetSpec = InsetLayout(insets: insets, child: titleNode)

        return OverlayLayout(child: photoNode, overlay: textInsetSpec)
    }
}

extension PhotoWithOutsetIconOverlay {
    nonisolated func outsetIconOverlayLayoutSpec(_ constrainedSize: SizeRange) -> any LayoutContainer {
        iconNode.style.preferredSize = CGSize(width: 40, height: 40)
        iconNode.style.layoutPosition = CGPoint(x: 150, y: 0)

        photoNode.style.preferredSize = CGSize(width: 150, height: 150)
        photoNode.style.layoutPosition = CGPoint(x: 40 / 2, y: 40 / 2)

        // Include the part of the badge that extends beyond the photo in the measured size.
        return AbsoluteLayout(sizing: .sizeToFit, children: [photoNode, iconNode])
    }
}

extension FlexibleSeparatorSurroundingContent {
    nonisolated func flexibleSeparatorLayoutSpec(_ constrainedSize: SizeRange) -> any LayoutContainer {
        topSeparator.style.flexGrow = 1
        bottomSeparator.style.flexGrow = 1
        textNode.style.alignSelf = .center

        let verticalStackSpec = StackLayout.vertical()
        verticalStackSpec.spacing = 20
        verticalStackSpec.justifyContent = .center
        verticalStackSpec.children = [topSeparator, textNode, bottomSeparator]

        return InsetLayout(insets: LayoutInsets(top: 60, left: 0, bottom: 60, right: 0), child: verticalStackSpec)
    }
}

extension CornerLayoutSample {
    nonisolated func cornerLayoutSpec(_ constrainedSize: SizeRange) -> any LayoutContainer {
        photoNode.style.preferredSize = ImageSize.avatar
        iconNode.style.preferredSize = ImageSize.icon

        let badgeSpec = BackgroundLayout(child: badgeTextNode, background: badgeImageNode)
        let cornerSpec1 = CornerLayout(child: photoNode1, corner: dotNode, location: .topRight)
        let cornerSpec2 = CornerLayout(child: photoNode2, corner: badgeSpec, location: .topRight)
        let cornerSpec3 = CornerLayout(child: photoNode, corner: iconNode, location: .topRight)

        cornerSpec1.offset = CGPoint(x: -3, y: 3)

        let stackSpec = StackLayout.vertical()
        stackSpec.spacing = 40
        stackSpec.children = [cornerSpec1, cornerSpec2, cornerSpec3]
        return stackSpec
    }
}

extension UserProfileSample {
    nonisolated func userProfileLayoutSpec(_ constrainedSize: SizeRange) -> any LayoutContainer {
        let avatarBox = CornerLayout(child: avatarNode, corner: badgeNode, location: .bottomRight)
        avatarBox.offset = CGPoint(x: -6, y: -6)

        let textBox = StackLayout.vertical()
        textBox.justifyContent = .spaceAround
        textBox.children = [usernameNode, subtitleNode]

        let profileBox = StackLayout.horizontal()
        profileBox.spacing = 10
        profileBox.children = [avatarBox, textBox]

        // Let the text truncate instead of overflowing.
        let elements: [any LayoutElement] = [usernameNode, subtitleNode, textBox, profileBox]
        for element in elements {
            element.style.flexShrink = 1
        }

        return InsetLayout(
            insets: LayoutInsets(top: 120, left: 20, bottom: .infinity, right: 20),
            child: profileBox
        )
    }
}
