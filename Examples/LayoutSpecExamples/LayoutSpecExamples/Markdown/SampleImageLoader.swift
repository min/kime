import Kime
import UIKit

/// Draws the images of the Markdown samples (`sample://landscape`, `sample://sunset`, `sample://badge`)
/// and loads every other URL with the app's loader. A `MarkdownNode` uses it through `imageLoader`.
struct SampleImageLoader: ImageLoader {
    let fallback: any ImageLoader

    func loadImage(request: ImageRequest, context: ImageLoadContext) async throws -> ImageResponse {
        guard request.url.scheme == "sample" else {
            return try await fallback.loadImage(request: request, context: context)
        }
        // A short delay, as from a disk cache, so the placeholder shows for a moment.
        try await Task.sleep(for: .milliseconds(150))
        switch request.url.host {
        case "badge":
            return ImageResponse(image: PlaceholderImages.icon(size: CGSize(width: 40, height: 40)), source: .file)
        case "sunset":
            return ImageResponse(image: Self.sunset(size: CGSize(width: 800, height: 360)), source: .file)
        default:
            let image = PlaceholderImages.landscape(size: CGSize(width: 800, height: 450))
            return ImageResponse(image: image, source: .file)
        }
    }

    /// A wide sunset: an orange gradient over a dark sea.
    static func sunset(size: CGSize) -> UIImage {
        UIGraphicsImageRenderer(size: size).image { renderer in
            let context = renderer.cgContext
            let colors = [
                UIColor(red: 0.98, green: 0.55, blue: 0.24, alpha: 1).cgColor,
                UIColor(red: 0.62, green: 0.22, blue: 0.42, alpha: 1).cgColor,
            ]
            if let gradient = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: colors as CFArray,
                locations: [0, 1]
            ) {
                let end = CGPoint(x: 0, y: size.height * 0.7)
                context.drawLinearGradient(gradient, start: .zero, end: end, options: [])
            }
            UIColor(red: 1, green: 0.85, blue: 0.5, alpha: 1).setFill()
            context.fillEllipse(in: CGRect(
                x: size.width * 0.42, y: size.height * 0.42, width: size.width * 0.16, height: size.width * 0.16
            ))
            UIColor(red: 0.1, green: 0.14, blue: 0.3, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: size.height * 0.62, width: size.width, height: size.height * 0.38))
        }
    }
}
