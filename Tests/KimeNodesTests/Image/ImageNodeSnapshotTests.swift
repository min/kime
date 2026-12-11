import Foundation
import KimeCore
import KimeDisplay
import KimeLayout
@testable import KimeNodes
import KimeTestSupport
import KimeUITestSupport
import Testing
import UIKit

// Group: I (images).
// Upstream: Tests/ASImageNodeSnapshotTests.mm. Compared against upstream's reference images
// (Fixtures/ReferenceImages_64/ASImageNodeSnapshotTests).
//
// Upstream's `ASConfiguration` / `ASExperimentalDrawingGlobal` switch (UIGraphicsImageRenderer
// drawing) does not exist in Kime: that drawing path is the only one, so the tests that enabled it
// run unchanged without the configuration.

private let snapshotSuite = "ASImageNodeSnapshotTests"

/// Upstream `makeImageWithColor`: a solid image at the screen scale.
@MainActor private func makeImage(color: UIColor, size: CGSize) -> UIImage {
    ImageTestImages.solid(color, size: size, scale: ScreenScale.current)
}

/// Upstream `UIGraphicsBeginImageContext(100, 100)` filled blue (scale 1, opaque false).
private func blueSquare() -> UIImage {
    ImageTestImages.solid(.blue, size: CGSize(width: 100, height: 100), scale: 1)
}

/// The `light-dark` image of upstream's `TestAsset.xcassets` (1x light and dark PNGs), rebuilt as an
/// `UIImageAsset` because asset catalogs are not compiled into the test fixtures. Nil if the PNGs
/// are not in the fixtures.
@MainActor private func lightDarkAssetImage() -> UIImage? {
    let directory = Fixtures.root.appendingPathComponent("TestAsset.xcassets/light-dark.imageset", isDirectory: true)
    guard
        let light = UIImage(contentsOfFile: directory.appendingPathComponent("light.png").path),
        let dark = UIImage(contentsOfFile: directory.appendingPathComponent("dark.png").path) else { return nil }
    let asset = UIImageAsset()
    asset.register(light, with: UITraitCollection { $0.userInterfaceStyle = .light; $0.displayScale = 1 })
    asset.register(dark, with: UITraitCollection { $0.userInterfaceStyle = .dark; $0.displayScale = 1 })
    return asset.image(with: UITraitCollection { $0.userInterfaceStyle = .unspecified; $0.displayScale = 1 })
}

@Suite @MainActor struct ImageNodeSnapshotTests {
    private func verify(
        _ node: Node,
        test: String,
        identifier: String? = nil,
        style: UIUserInterfaceStyle? = nil,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let reference = SnapshotReference(suite: snapshotSuite, test: test, identifier: identifier)
        var result: SnapshotComparison?
        if let style {
            UITraitCollection(userInterfaceStyle: style).performAsCurrent {
                result = SnapshotSupport.verify(node, reference)
            }
        } else {
            result = SnapshotSupport.verify(node, reference)
        }
        guard let result else {
            Issue.record("snapshot was not taken", sourceLocation: sourceLocation)
            return
        }
        #expect(result.matches, "\(result)", sourceLocation: sourceLocation)
    }

    // upstream: ASImageNodeSnapshotTests.testRenderLogoSquare
    @Test func renderLogoSquare() {
        // trivial test case to ensure ASSnapshotTestCase works
        let imageNode = ImageNode()
        imageNode.image = ImageTestImages.logoSquare()
        sizeToFit(imageNode, CGSize(width: 100, height: 100))

        verify(imageNode, test: "testRenderLogoSquare")
    }

    // upstream: ASImageNodeSnapshotTests.testForcedScaling
    @Test func forcedScaling() throws {
        let forcedImageSize = CGSize(width: 100, height: 100)

        let imageNode = ImageNode()
        imageNode.forcedSize = forcedImageSize
        imageNode.image = ImageTestImages.logoSquare()

        // Snapshot testing requires that node is formally laid out.
        imageNode.style.width = Dimension(points: forcedImageSize.width)
        imageNode.style.height = Dimension(points: forcedImageSize.height)
        sizeToFit(imageNode, forcedImageSize)
        verify(imageNode, test: "testForcedScaling", identifier: "first")

        imageNode.style.width = Dimension(points: 200)
        imageNode.style.height = Dimension(points: 200)
        sizeToFit(imageNode, CGSize(width: 200, height: 200))
        verify(imageNode, test: "testForcedScaling", identifier: "second")

        let contents = try #require(imageNode.contents)
        #expect(CFGetTypeID(contents as CFTypeRef) == CGImage.typeID, "contents should be a CGImage")
        let image = contents as! CGImage
        #expect(
            CGFloat(image.width) == forcedImageSize.width * imageNode.contentsScale
                && CGFloat(image.height) == forcedImageSize.height * imageNode.contentsScale,
            "Contents should be 100 x 100 by contents scale."
        )
    }

    // upstream: ASImageNodeSnapshotTests.testTintColorOnNodePropertyAlwaysTemplate
    @Test func tintColorOnNodePropertyAlwaysTemplate() {
        let test = ImageTestImages.logoSquare()
        let node = ImageNode()
        node.image = test.withRenderingMode(.alwaysTemplate)
        node.tintColor = .red
        sizeToFit(node, test.size)
        // Tint color should change view
        verify(node, test: "testTintColorOnNodePropertyAlwaysTemplate", identifier: "red_tint")

        node.tintColor = .blue
        // Tint color should change view
        verify(node, test: "testTintColorOnNodePropertyAlwaysTemplate", identifier: "blue_tint")
    }

    // upstream: ASImageNodeSnapshotTests.testTintColorOnGrayscaleNodePropertyAlwaysTemplate
    @Test func tintColorOnGrayscaleNodePropertyAlwaysTemplate() {
        // Upstream enabled ASExperimentalDrawingGlobal here; Kime always draws that way.
        let test = ImageTestImages.logoSquareBlack()
        let node = ImageNode()
        node.image = test.withRenderingMode(.alwaysTemplate)
        node.tintColor = .red
        sizeToFit(node, test.size)
        // Tint color should change view
        verify(node, test: "testTintColorOnGrayscaleNodePropertyAlwaysTemplate", identifier: "red_tint")

        node.tintColor = .blue
        // Tint color should change view
        verify(node, test: "testTintColorOnGrayscaleNodePropertyAlwaysTemplate", identifier: "blue_tint")
    }

    // upstream: ASImageNodeSnapshotTests.testTintColorOnNodePropertyAutomatic
    @Test func tintColorOnNodePropertyAutomatic() {
        let test = ImageTestImages.logoSquare()
        let node = ImageNode()
        node.image = test
        // Tint color should not change view since it depends on being contained within certain views
        // for automatic rendering to utilize tint color.
        node.tintColor = .red
        sizeToFit(node, test.size)
        verify(node, test: "testTintColorOnNodePropertyAutomatic")
    }

    // upstream: ASImageNodeSnapshotTests.testTintColorOnNodePropertyAlwaysOriginal
    @Test func tintColorOnNodePropertyAlwaysOriginal() {
        let test = ImageTestImages.logoSquare()
        let node = ImageNode()
        node.image = test.withRenderingMode(.alwaysOriginal)
        // Tint color should not have changed since the image render mode is original
        node.tintColor = .red
        sizeToFit(node, test.size)
        verify(node, test: "testTintColorOnNodePropertyAlwaysOriginal")
    }

    // upstream: ASImageNodeSnapshotTests.testTintColorOnNodePropertyAlwaysTemplateLayerBackedNode
    @Test func tintColorOnNodePropertyAlwaysTemplateLayerBackedNode() {
        // Test support for layerBacked image node tinting
        let test = ImageTestImages.logoSquare()
        let node = ImageNode()
        node.isLayerBacked = true
        node.tintColor = .red
        node.image = test.withRenderingMode(.alwaysTemplate)
        sizeToFit(node, test.size)
        verify(node, test: "testTintColorOnNodePropertyAlwaysTemplateLayerBackedNode")
    }

    // upstream: ASImageNodeSnapshotTests.testTintColorInheritsFromSupernodeLayerBacked
    @Test func tintColorInheritsFromSupernodeLayerBacked() {
        // Test support for layerBacked image node tinting
        let container = Node()
        container.isLayerBacked = true
        container.tintColor = .red
        let test = ImageTestImages.logoSquare()
        let node = ImageNode()
        node.isLayerBacked = true
        node.tintColor = .red
        node.image = test.withRenderingMode(.alwaysTemplate)
        container.add(subnode: node)
        container.style.preferredSize = test.size
        sizeToFit(node, test.size)
        verify(node, test: "testTintColorInheritsFromSupernodeLayerBacked")
    }

    // upstream: ASImageNodeSnapshotTests.testTintColorInheritsFromSupernodeViewBacked
    @Test func tintColorInheritsFromSupernodeViewBacked() {
        // Test support for layerBacked image node tinting
        let container = Node()
        container.isLayerBacked = false
        container.tintColor = .red
        let test = ImageTestImages.logoSquare()
        let node = ImageNode()
        node.isLayerBacked = true
        node.image = test.withRenderingMode(.alwaysTemplate)
        container.add(subnode: node)
        container.style.preferredSize = test.size
        sizeToFit(node, test.size)
        verify(node, test: "testTintColorInheritsFromSupernodeViewBacked")
    }

    // upstream: ASImageNodeSnapshotTests.testRoundedCornerBlock
    @Test func roundedCornerBlock() throws {
        let result = blueSquare()

        let traitCollection = TraitCollection(uiTraitCollection: UITraitCollection.current)

        let rounded = try #require(ImageModification.roundBorder(borderWidth: 2, borderColor: .red).transform(
            result,
            traitCollection
        ))
        let node = ImageNode()
        node.image = rounded
        sizeToFit(node, rounded.size)
        verify(node, test: "testRoundedCornerBlock")
    }

    // upstream: ASImageNodeSnapshotTests.testTintColorBlock
    @Test func tintColorBlock() throws {
        let result = blueSquare()

        let rounded = try #require(ImageModification.tint(color: .red).transform(result, .default))
        let node = ImageNode()
        node.image = rounded
        sizeToFit(node, rounded.size)
        verify(node, test: "testTintColorBlock")
    }

    // upstream: ASImageNodeSnapshotTests.testUIGraphicsRendererDrawingExperiment
    @Test func uiGraphicsRendererDrawingExperiment() {
        // Test to ensure that rendering with UIGraphicsRenderer don't regress. Upstream enabled
        // ASExperimentalDrawingGlobal here; Kime always draws that way.
        let imageNode = ImageNode()
        imageNode.image = ImageTestImages.logoSquare()
        sizeToFit(imageNode, CGSize(width: 100, height: 100))
        verify(imageNode, test: "testUIGraphicsRendererDrawingExperiment")
    }

    // upstream: ASImageNodeSnapshotTests.testDynamicAssetImage
    @Test func dynamicAssetImage() throws {
        let image = try #require(
            lightDarkAssetImage(),
            "TestAsset.xcassets/light-dark.imageset is not in the copied fixtures"
        )
        let node = ImageNode()
        node.image = image
        sizeToFit(node, image.size)

        verify(node, test: "testDynamicAssetImage", identifier: "user_interface_style_light", style: .light)
        verify(node, test: "testDynamicAssetImage", identifier: "user_interface_style_dark", style: .dark)
    }

    // upstream: ASImageNodeSnapshotTests.testDynamicTintColor
    @Test func dynamicTintColor() {
        let image = makeImage(color: .red, size: CGSize(width: 100, height: 100)).withRenderingMode(.alwaysTemplate)
        let tintColor = UIColor.systemBackground
        let node = ImageNode()

        node.image = image
        node.tintColor = tintColor

        sizeToFit(node, image.size)

        verify(node, test: "testDynamicTintColor", identifier: "user_interface_style_light", style: .light)
        verify(node, test: "testDynamicTintColor", identifier: "user_interface_style_dark", style: .dark)
    }
}
