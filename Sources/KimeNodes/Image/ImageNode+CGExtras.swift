import KimeCore
import UIKit

extension ImageNode {
    /// Decides how to scale and crop an image to fit `boundsSize` without wasting memory on upscaling.
    nonisolated package static func croppedImageBackingSizeAndDrawRect(
        sourceImageSize: CGSize,
        boundsSize: CGSize,
        contentMode: UIView.ContentMode,
        cropRect: CGRect,
        forceUpscaling: Bool,
        forcedSize: CGSize
    ) -> (backingSize: CGSize, drawRect: CGRect) {
        var destinationWidth = CGFloat(Self.sizeT(boundsSize.width))
        var destinationHeight = CGFloat(Self.sizeT(boundsSize.height))
        let boundsAspectRatio = destinationWidth / destinationHeight

        let cropToRectDimensions = !cropRect.isEmpty
        var minimumDestinationSize = sourceImageSize
        if cropToRectDimensions {
            minimumDestinationSize = CGSize(
                width: boundsSize.width / cropRect.size.width,
                height: boundsSize.height / cropRect.size.height
            )
        } else if contentMode == .scaleAspectFill {
            minimumDestinationSize = sizeFit(aspectRatio: boundsAspectRatio, constraints: sourceImageSize)
        } else if contentMode == .scaleAspectFit {
            minimumDestinationSize = sizeFill(aspectRatio: boundsAspectRatio, destinationSize: sourceImageSize)
        }

        if forcedSize != .zero {
            destinationWidth = CGFloat(Self.sizeT(forcedSize.width.rounded()))
            destinationHeight = CGFloat(Self.sizeT(forcedSize.height.rounded()))
        } else if !forceUpscaling,
                  minimumDestinationSize.width * minimumDestinationSize.height < destinationWidth * destinationHeight {
            destinationWidth = CGFloat(Self.sizeT(minimumDestinationSize.width.rounded()))
            destinationHeight = CGFloat(Self.sizeT(minimumDestinationSize.height.rounded()))
            if destinationWidth == 0 || destinationHeight == 0 {
                return (.zero, .zero)
            }
        }

        let sourceImageAspectRatio = sourceImageSize.width / sourceImageSize.height
        var scaledSize = CGSize(width: destinationWidth, height: destinationHeight)
        if cropToRectDimensions {
            scaledSize = CGSize(
                width: boundsSize.width / cropRect.size.width,
                height: boundsSize.height / cropRect.size.height
            )
        } else if contentMode == .scaleAspectFill {
            scaledSize = sizeFill(aspectRatio: sourceImageAspectRatio, destinationSize: scaledSize)
        } else if contentMode == .scaleAspectFit {
            scaledSize = sizeFit(aspectRatio: sourceImageAspectRatio, constraints: scaledSize)
        }

        let origin = if cropToRectDimensions {
            CGPoint(x: -cropRect.origin.x * scaledSize.width, y: -cropRect.origin.y * scaledSize.height)
        } else if contentMode == .scaleAspectFill {
            CGPoint(
                x: (destinationWidth - scaledSize.width) * cropRect.origin.x,
                y: (destinationHeight - scaledSize.height) * cropRect.origin.y
            )
        } else {
            CGPoint(x: (destinationWidth - scaledSize.width) / 2, y: (destinationHeight - scaledSize.height) / 2)
        }
        return (CGSize(width: destinationWidth, height: destinationHeight), CGRect(origin: origin, size: scaledSize))
    }

    nonisolated private static func sizeFill(aspectRatio: CGFloat, destinationSize: CGSize) -> CGSize {
        aspectRatio > destinationSize.width / destinationSize.height
            ? CGSize(width: destinationSize.height * aspectRatio, height: destinationSize.height)
            : CGSize(width: destinationSize.width, height: (destinationSize.width / aspectRatio).rounded())
    }

    nonisolated private static func sizeFit(aspectRatio: CGFloat, constraints: CGSize) -> CGSize {
        aspectRatio > constraints.width / constraints.height
            ? CGSize(width: constraints.width, height: constraints.width / aspectRatio)
            : CGSize(width: constraints.height * aspectRatio, height: constraints.height)
    }

    nonisolated private static func sizeT(_ value: CGFloat) -> UInt {
        guard value.isFinite, value > 0 else { return 0 }
        return value >= CGFloat(UInt.max) ? UInt.max : UInt(value)
    }
}
