import Kime
import UIKit

/// Supplies a local illustration when a request fails or the sample runs offline.
final class FallbackImageDownloader: ImageLoader {
    let network: URLSessionImageLoader
    let forceOffline: Bool

    init(network: URLSessionImageLoader = .shared, forceOffline: Bool) {
        self.network = network
        self.forceOffline = forceOffline
    }

    func loadImage(request: ImageRequest, context: ImageLoadContext) async throws -> ImageResponse {
        if !forceOffline {
            do {
                return try await network.loadImage(request: request, context: context)
            } catch {
                // Fall back to the placeholder below unless the node cancelled the load.
                try Task.checkCancellation()
            }
        }
        return ImageResponse(image: PlaceholderImages.image(for: request.url), source: .file)
    }
}

/// Local artwork shared by the gallery’s image examples.
enum PlaceholderImages {
    static func image(for url: URL) -> UIImage {
        url.deletingPathExtension().lastPathComponent.hasSuffix("-icon") ? icon() : landscape()
    }

    /// A square landscape: sky gradient, sun, two mountain ridges.
    static func landscape(size: CGSize = CGSize(width: 300, height: 300)) -> UIImage {
        UIGraphicsImageRenderer(size: size).image { renderer in
            let context = renderer.cgContext
            let sky = [UIColor(red: 0.36, green: 0.62, blue: 0.93, alpha: 1).cgColor, UIColor.dusk.cgColor]
            if let gradient = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: sky as CFArray,
                locations: [0, 1]
            ) {
                context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
            }
            UIColor(red: 1, green: 0.93, blue: 0.6, alpha: 1).setFill()
            context.fillEllipse(in: CGRect(
                x: size.width * 0.62,
                y: size.height * 0.18,
                width: size.width * 0.2,
                height: size.width * 0.2
            ))

            func ridge(_ points: [CGPoint], color: UIColor) {
                let path = UIBezierPath()
                path.move(to: CGPoint(x: 0, y: size.height))
                for point in points {
                    path.addLine(to: CGPoint(x: point.x * size.width, y: point.y * size.height))
                }
                path.addLine(to: CGPoint(x: size.width, y: size.height))
                path.close()
                color.setFill()
                path.fill()
            }
            ridge(
                [
                    CGPoint(x: 0, y: 0.6),
                    CGPoint(x: 0.3, y: 0.38),
                    CGPoint(x: 0.55, y: 0.6),
                    CGPoint(x: 0.8, y: 0.45),
                    CGPoint(x: 1, y: 0.58),
                ],
                color: UIColor(red: 0.3, green: 0.42, blue: 0.5, alpha: 1)
            )
            ridge(
                [CGPoint(x: 0, y: 0.78), CGPoint(x: 0.4, y: 0.62), CGPoint(x: 0.7, y: 0.75), CGPoint(x: 1, y: 0.66)],
                color: UIColor(red: 0.18, green: 0.4, blue: 0.26, alpha: 1)
            )
        }
    }

    /// A round, coloured badge with a leaf.
    static func icon(size: CGSize = CGSize(width: 120, height: 120)) -> UIImage {
        UIGraphicsImageRenderer(size: size).image { renderer in
            UIColor.customOrange.setFill()
            renderer.cgContext.fill(CGRect(origin: .zero, size: size))
            let configuration = UIImage.SymbolConfiguration(pointSize: size.width * 0.5, weight: .bold)
            if let leaf = UIImage(systemName: "leaf.fill", withConfiguration: configuration)?
                .withTintColor(.dusk, renderingMode: .alwaysOriginal) {
                let origin = CGPoint(x: (size.width - leaf.size.width) / 2, y: (size.height - leaf.size.height) / 2)
                leaf.draw(at: origin)
            }
        }
    }
}
