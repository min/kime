import Kime
import UIKit

/// Shared base for the gallery’s single-node layouts. Subclasses can be created on any thread.
class LayoutExampleNode: Node {
    /// The layout this node uses, fixed when it is created.
    nonisolated let syntax: LayoutSyntax

    nonisolated required override init() {
        syntax = LayoutSyntax.current
        super.init()
        managesSubnodes = true
        backgroundColor = .white
    }

    /// The example's title in the overview.
    nonisolated class var title: String {
        assertionFailure("All layout example nodes must provide a title!")
        return ""
    }

    /// The overview's second line, if any.
    nonisolated class var descriptionTitle: String? {
        nil
    }
}

// MARK: - Header with left and right justified text

final class HeaderWithRightAndLeftItems: LayoutExampleNode {
    nonisolated let userNameNode = TextNode()
    nonisolated let postLocationNode = TextNode()
    nonisolated let postTimeNode = TextNode()

    nonisolated required init() {
        super.init()

        userNameNode.attributedText = .bold("hannahmbanana", fontSize: 20, color: .darkBlue)
        userNameNode.lineLimit = 1
        userNameNode.truncationMode = .byTruncatingTail

        postLocationNode.attributedText = .bold("Sunset Beach, San Francisco, CA", fontSize: 20, color: .lightBlue)
        postLocationNode.lineLimit = 1
        postLocationNode.truncationMode = .byTruncatingTail

        postTimeNode.attributedText = .bold("30m", fontSize: 20, color: .lightGray)
        postTimeNode.lineLimit = 1
        postTimeNode.truncationMode = .byTruncatingTail
    }

    nonisolated override class var title: String {
        "Post header"
    }

    nonisolated override class var descriptionTitle: String? {
        "Keeps the timestamp beside a flexible text column."
    }

    nonisolated override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
        syntax == .builder ? headerLayoutBody(sizeRange) : headerLayoutSpec(sizeRange)
    }
}

// MARK: - Photo with inset text overlay

final class PhotoWithInsetTextOverlay: LayoutExampleNode {
    nonisolated let photoNode = AsyncImageNode()
    nonisolated let titleNode = TextNode()

    nonisolated required init() {
        super.init()

        backgroundColor = .clear

        photoNode
            .url =
            URL(string: "http://texturegroup.org/static/images/layout-examples-photo-with-inset-text-overlay-photo.png")
        photoNode.willRender = { context, _ in
            let bounds = context.boundingBoxOfClipPath
            context.addPath(CGPath(roundedRect: bounds, cornerWidth: 10, cornerHeight: 10, transform: nil))
            context.clip()
        }

        titleNode.attributedText = .bold("family fall hikes", fontSize: 16, color: .white)
        titleNode.truncationAttributedText = .bold("...", fontSize: 16, color: .white)
        titleNode.lineLimit = 2
        titleNode.truncationMode = .byTruncatingTail
    }

    nonisolated override class var title: String {
        "Photo caption"
    }

    nonisolated override class var descriptionTitle: String? {
        "Pins a caption inside the photo."
    }

    nonisolated override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
        syntax == .builder ? insetTextOverlayLayoutBody(sizeRange) : insetTextOverlayLayoutSpec(sizeRange)
    }
}

// MARK: - Photo with outset icon overlay

class PhotoWithOutsetIconOverlay: LayoutExampleNode {
    nonisolated let photoNode = AsyncImageNode()
    nonisolated let iconNode = AsyncImageNode()

    nonisolated required init() {
        super.init()

        photoNode
            .url =
            URL(
                string: "http://texturegroup.org/static/images/layout-examples-photo-with-outset-icon-overlay-photo.png"
            )

        iconNode
            .url =
            URL(string: "http://texturegroup.org/static/images/layout-examples-photo-with-outset-icon-overlay-icon.png")
        iconNode.imageModification = ImageModification { image, _ in
            image.makeCircularImage(size: CGSize(width: 60, height: 60), borderWidth: 10)
        }
    }

    nonisolated override class var title: String {
        "Photo badge"
    }

    nonisolated override class var descriptionTitle: String? {
        "Extends a badge beyond the photo’s edge."
    }

    nonisolated override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
        syntax == .builder ? outsetIconOverlayLayoutBody(sizeRange) : outsetIconOverlayLayoutSpec(sizeRange)
    }
}

// MARK: - Flexible separators surrounding content

final class FlexibleSeparatorSurroundingContent: LayoutExampleNode {
    nonisolated let topSeparator = ImageNode()
    nonisolated let bottomSeparator = ImageNode()
    nonisolated let textNode = TextNode()

    nonisolated required init() {
        super.init()

        topSeparator.image = UIImage.resizableRoundedImage(cornerRadius: 1, cornerColor: .black, fillColor: .black)
        textNode.attributedText = .bold("this is a long text node", fontSize: 16, color: .black)
        bottomSeparator.image = UIImage.resizableRoundedImage(cornerRadius: 1, cornerColor: .black, fillColor: .black)
    }

    nonisolated override class var title: String {
        "Flexible separators"
    }

    nonisolated override class var descriptionTitle: String? {
        "Fills the space on either side of a label."
    }

    nonisolated override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
        syntax == .builder ? flexibleSeparatorLayoutBody(sizeRange) : flexibleSeparatorLayoutSpec(sizeRange)
    }
}

// MARK: - Corner layout

final class CornerLayoutSample: PhotoWithOutsetIconOverlay {
    nonisolated let photoNode1 = ImageNode()
    nonisolated let photoNode2 = ImageNode()
    nonisolated let dotNode = ImageNode()
    nonisolated let badgeTextNode = TextNode()
    nonisolated let badgeImageNode = ImageNode()

    enum ImageSize {
        static let avatar = CGSize(width: 100, height: 100)
        static let icon = CGSize(width: 26, height: 26)
    }

    enum ImageColor {
        static let avatar = UIColor.lightGray
        static let icon = UIColor.red
    }

    nonisolated required init() {
        super.init()

        let avatarImage = UIImage.draw(size: ImageSize.avatar, fillColor: ImageColor.avatar) {
            UIBezierPath(
                roundedRect: CGRect(origin: .zero, size: ImageSize.avatar),
                cornerRadius: ImageSize.avatar.width / 20
            )
        }
        let iconImage = UIImage.draw(size: ImageSize.icon, fillColor: ImageColor.icon) {
            UIBezierPath(ovalIn: CGRect(origin: .zero, size: ImageSize.icon))
        }

        photoNode1.image = avatarImage
        photoNode2.image = avatarImage
        dotNode.image = iconImage

        badgeTextNode.attributedText = .bold(" 999+ ", fontSize: 20, color: .white)
        badgeImageNode.image = UIImage.resizableRoundedImage(cornerRadius: 12, cornerColor: .clear, fillColor: .red)
    }

    nonisolated override class var title: String {
        "Corner badges"
    }

    nonisolated override class var descriptionTitle: String? {
        "Anchors three badge styles to an image."
    }

    nonisolated override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
        syntax == .builder ? cornerLayoutBody(sizeRange) : cornerLayoutSpec(sizeRange)
    }
}

// MARK: - User profile

final class UserProfileSample: LayoutExampleNode {
    nonisolated let badgeNode = ImageNode()
    nonisolated let avatarNode = ImageNode()
    nonisolated let usernameNode = TextNode()
    nonisolated let subtitleNode = TextNode()

    enum ImageSize {
        static let avatar = CGSize(width: 44, height: 44)
        static let badge = CGSize(width: 15, height: 15)
    }

    enum ImageColor {
        static let avatar = UIColor.lightGray
        static let badge = UIColor.red
    }

    nonisolated required init() {
        super.init()

        avatarNode.image = UIImage.draw(size: ImageSize.avatar, fillColor: ImageColor.avatar) {
            UIBezierPath(ovalIn: CGRect(origin: .zero, size: ImageSize.avatar))
        }
        badgeNode.image = UIImage.draw(size: ImageSize.badge, fillColor: ImageColor.badge) {
            UIBezierPath(ovalIn: CGRect(origin: .zero, size: ImageSize.badge))
        }

        makeSingleLine(for: usernameNode, with: "Hello world", fontSize: 17, textColor: .black)
        makeSingleLine(
            for: subtitleNode,
            with: "This is a long long subtitle, with a long long appended string.",
            fontSize: 14,
            textColor: .lightGray
        )
    }

    nonisolated private func makeSingleLine(
        for node: TextNode,
        with text: String,
        fontSize: CGFloat,
        textColor: UIColor
    ) {
        node.attributedText = .bold(text, fontSize: fontSize, color: textColor)
        node.lineLimit = 1
    }

    nonisolated override class var title: String {
        "User profile"
    }

    nonisolated override class var descriptionTitle: String? {
        "Fits an avatar, name, and subtitle in one row."
    }

    nonisolated override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
        syntax == .builder ? userProfileLayoutBody(sizeRange) : userProfileLayoutSpec(sizeRange)
    }
}
