import KimeCore
import KimeDisplay
import KimeLayout
import UIKit

extension ImageNode {
    struct DrawParameters: Sendable {
        var image: UIImage?
        var isOpaque: Bool
        var bounds: CGRect
        var contentsScale: CGFloat
        var backgroundColor: UIColor?
        var tintColor: UIColor?
        var contentMode: UIView.ContentMode
        var isCropEnabled: Bool
        var forceUpscaling: Bool
        var forcedSize: CGSize
        var cropRect: CGRect
        var cropDisplayBounds: CGRect
        var imageModification: ImageModification?
        var willDisplayNodeContent: ContextModifier?
        var didDisplayNodeContent: ContextModifier?
        var traitCollection: TraitCollection
        var didDraw: (@Sendable (WeakMap<ContentsKey, UIImage>.Entry) -> Void)?
    }

    struct ContentsKey: Hashable, Sendable {
        var image: UIImage
        var backingSize: CGSize
        var imageDrawRect: CGRect
        var isOpaque: Bool
        var backgroundColor: UIColor?
        var tintColor: UIColor?
        var imageModification: ImageModification?
        var userInterfaceStyle: UIUserInterfaceStyle

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.image === rhs.image && lhs.backingSize == rhs.backingSize && lhs.imageDrawRect == rhs.imageDrawRect
                && lhs.isOpaque == rhs.isOpaque && lhs.backgroundColor == rhs.backgroundColor
                && lhs.tintColor == rhs.tintColor && lhs.imageModification == rhs.imageModification
                && lhs.userInterfaceStyle == rhs.userInterfaceStyle
        }

        func hash(into hasher: inout Hasher) {
            hasher.combine(ObjectIdentifier(image))
            hasher.combine(backingSize.width)
            hasher.combine(backingSize.height)
            hasher.combine(imageDrawRect.origin.x)
            hasher.combine(imageDrawRect.origin.y)
            hasher.combine(imageDrawRect.size.width)
            hasher.combine(imageDrawRect.size.height)
            hasher.combine(isOpaque)
            hasher.combine(backgroundColor)
            hasher.combine(tintColor)
            hasher.combine(imageModification)
            hasher.combine(userInterfaceStyle)
        }
    }

    nonisolated static let contentsCache = WeakMap<ContentsKey, UIImage>()

    nonisolated static func displayImage(
        with parameters: DrawParameters?,
        isCancelled: @Sendable () -> Bool
    ) -> UIImage? {
        guard let parameters, var image = parameters.image else { return nil }

        let contentMode = parameters.contentMode
        let contentsScale = parameters.contentsScale
        let bounds = parameters.isCropEnabled && !parameters.cropDisplayBounds.isEmpty
            ? parameters.cropDisplayBounds : parameters.bounds
        assert(contentsScale > 0, "invalid contentsScale at display time")

        if image.capInsets != .zero {
            if let modification = parameters.imageModification {
                image = modification.transform(image, parameters.traitCollection) ?? image
            }
            return image
        }

        let imageSizeInPixels = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        let boundsSizeInPixels = CGSize(
            width: (bounds.size.width * contentsScale).rounded(.down),
            height: (bounds.size.height * contentsScale).rounded(.down)
        )
        let contentModeSupported = contentMode == .scaleAspectFill || contentMode == .scaleAspectFit
            || contentMode == .center

        if boundsSizeInPixels.width * contentsScale < 1 || boundsSizeInPixels.height * contentsScale < 1
            || imageSizeInPixels.width < 1 || imageSizeInPixels.height < 1 {
            return nil
        }

        let backingSize: CGSize
        let imageDrawRect: CGRect
        if !parameters.isCropEnabled || !contentModeSupported {
            backingSize = imageSizeInPixels
            imageDrawRect = CGRect(origin: .zero, size: backingSize)
        } else {
            var forcedSize = parameters.forcedSize
            if forcedSize != .zero {
                forcedSize.width *= contentsScale
                forcedSize.height *= contentsScale
            }
            (backingSize, imageDrawRect) = croppedImageBackingSizeAndDrawRect(
                sourceImageSize: imageSizeInPixels,
                boundsSize: boundsSizeInPixels,
                contentMode: contentMode,
                cropRect: parameters.cropRect,
                forceUpscaling: parameters.forceUpscaling,
                forcedSize: forcedSize
            )
        }

        if backingSize.width <= 0 || backingSize.height <= 0
            || imageDrawRect.size.width <= 0 || imageDrawRect.size.height <= 0 {
            return nil
        }

        let key = ContentsKey(
            image: image,
            backingSize: backingSize,
            imageDrawRect: imageDrawRect,
            isOpaque: parameters.isOpaque,
            backgroundColor: parameters.backgroundColor,
            tintColor: parameters.tintColor,
            imageModification: parameters.imageModification,
            userInterfaceStyle: UIUserInterfaceStyle(rawValue: parameters.traitCollection.userInterfaceStyle.rawValue)
                ?? .unspecified
        )
        if isCancelled() {
            return nil
        }

        if parameters.willDisplayNodeContent != nil || parameters.didDisplayNodeContent != nil {
            return createContents(for: key, parameters: parameters, isCancelled: isCancelled)
        }
        guard let entry = contents(for: key, parameters: parameters, isCancelled: isCancelled) else { return nil }
        parameters.didDraw?(entry)
        return entry.value
    }

    nonisolated static func contents(
        for key: ContentsKey,
        parameters: DrawParameters,
        isCancelled: @Sendable () -> Bool
    ) -> WeakMap<ContentsKey, UIImage>.Entry? {
        if let entry = contentsCache.entry(forKey: key) {
            return entry
        }
        guard let contents = createContents(for: key, parameters: parameters, isCancelled: isCancelled) else { return nil }
        return contentsCache.set(contents, forKey: key)
    }

    nonisolated static func createContents(
        for key: ContentsKey,
        parameters: DrawParameters,
        isCancelled: @Sendable () -> Bool
    ) -> UIImage? {
        if isCancelled() {
            return nil
        }
        let image = key.image
        let rendered = withoutActuallyEscaping(isCancelled) { isCancelled in
            NodeGraphics.makeImage(
                traitCollection: parameters.traitCollection,
                size: key.backingSize,
                opaque: key.isOpaque,
                scale: 1,
                sourceImage: image,
                isCancelled: isCancelled
            ) { context in
                var contextIsClean = true
                if let willDisplay = parameters.willDisplayNodeContent {
                    willDisplay(context, parameters)
                    contextIsClean = false
                }
                if key.isOpaque, let backgroundColor = key.backgroundColor {
                    backgroundColor.setFill()
                    UIRectFill(CGRect(origin: .zero, size: key.backingSize))
                    contextIsClean = false
                }
                let canUseCopy = contextIsClean || Self.isAlphaInfoOpaque(image.cgImage?.alphaInfo)
                if image.renderingMode == .alwaysTemplate, let tintColor = key.tintColor {
                    tintColor.setFill()
                }
                image.draw(in: key.imageDrawRect, blendMode: canUseCopy ? .copy : .normal, alpha: 1)
                parameters.didDisplayNodeContent?(context, parameters)
            }
        }
        guard var result = rendered else { return nil }
        if image.capInsets != .zero {
            result = result.resizableImage(withCapInsets: image.capInsets, resizingMode: image.resizingMode)
        }
        if let modification = key.imageModification {
            guard let modified = modification.transform(result, parameters.traitCollection) else { return nil }
            result = modified
        }
        return result
    }

    nonisolated private static func isAlphaInfoOpaque(_ info: CGImageAlphaInfo?) -> Bool {
        switch info {
        case .none?, .noneSkipFirst?, .noneSkipLast?: true
        default: false
        }
    }
}
