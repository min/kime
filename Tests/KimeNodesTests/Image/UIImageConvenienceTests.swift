import Foundation
import KimeDisplay
@testable import KimeNodes
import KimeTestSupport
import KimeUITestSupport
import Testing
import UIKit

// Group: I (images).
// Upstream: Tests/UIImage+ASConvenienceTests.mm (suite `UIImage_ASConvenienceTests`). Compared
// against upstream's reference images (Fixtures/ReferenceImages_64/UIImage_ASConvenienceTests).

private let snapshotSuite = "UIImage_ASConvenienceTests"

@Suite @MainActor struct UIImageConvenienceTests {
    private func verify(_ node: Node, test: String, sourceLocation: SourceLocation = #_sourceLocation) {
        let result = SnapshotSupport.verify(node, SnapshotReference(suite: snapshotSuite, test: test))
        #expect(result.matches, "\(result)", sourceLocation: sourceLocation)
    }

    // upstream: UIImage_ASConvenienceTests.testRoundedPartial
    @Test func roundedPartial() {
        let node = ImageNode()
        let image = UIImage.resizableRoundedImage(
            cornerRadius: 50,
            cornerColor: .red,
            fillColor: .green,
            borderColor: .blue,
            borderWidth: 4,
            roundedCorners: [.topLeft, .bottomRight],
            scale: 2,
            traitCollection: .default
        )

        node.image = image
        sizeToFit(node, CGSize(width: 1000, height: 1000))
        verify(node, test: "testRoundedPartial")
    }

    // upstream: UIImage_ASConvenienceTests.testRoundedAllCorners
    @Test func roundedAllCorners() {
        let node = ImageNode()
        let image = UIImage.resizableRoundedImage(
            cornerRadius: 50,
            cornerColor: .red,
            fillColor: .green,
            borderColor: .blue,
            borderWidth: 4,
            traitCollection: .default
        )

        node.image = image
        sizeToFit(node, CGSize(width: 1000, height: 1000))
        verify(node, test: "testRoundedAllCorners")
    }

    // upstream: UIImage_ASConvenienceTests.testRoundedBorderless
    @Test func roundedBorderless() {
        let node = ImageNode()
        let image = UIImage.resizableRoundedImage(
            cornerRadius: 50,
            cornerColor: .red,
            fillColor: .green,
            traitCollection: .default
        )

        node.image = image
        sizeToFit(node, CGSize(width: 1000, height: 1000))
        verify(node, test: "testRoundedBorderless")
    }
}
