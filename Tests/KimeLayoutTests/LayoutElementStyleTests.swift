import CoreGraphics
@testable import KimeLayout
import Synchronization
import Testing

/// Records the properties a style reports through its `onChange` handler.
private final class StyleChangeRecorder: Sendable {
    private let changes = Mutex<[LayoutStyle.Property]>([])

    var propertyNameChanged: LayoutStyle.Property? {
        changes.withLock { $0.last }
    }

    var allChanges: [LayoutStyle.Property] {
        changes.withLock { $0 }
    }

    func record(property: LayoutStyle.Property) {
        changes.withLock { $0.append(property) }
    }
}

@Suite struct LayoutStyleTests {
    // upstream: ASLayoutStyleTests.testSettingSize
    @Test func settingSize() {
        let style = LayoutStyle()

        style.width = Dimension(points: 100)
        style.height = Dimension(points: 100)
        #expect(style.width == Dimension(points: 100))
        #expect(style.height == Dimension(points: 100))

        style.minWidth = Dimension(points: 100)
        style.minHeight = Dimension(points: 100)
        #expect(style.width == Dimension(points: 100))
        #expect(style.height == Dimension(points: 100))

        style.maxWidth = Dimension(points: 100)
        style.maxHeight = Dimension(points: 100)
        #expect(style.width == Dimension(points: 100))
        #expect(style.height == Dimension(points: 100))
    }

    // upstream: ASLayoutStyleTests.testSettingSizeViaCGSize
    @Test func settingSizeViaCGSize() {
        let style = LayoutStyle()

        #expect(style.preferredSize == .zero)

        let size = CGSize(width: 100, height: 100)

        style.preferredSize = size
        #expect(style.preferredSize == size)
        #expect(style.width == Dimension(points: size.width))
        #expect(style.height == Dimension(points: size.height))

        style.minSize = size
        #expect(style.minWidth == Dimension(points: size.width))
        #expect(style.minHeight == Dimension(points: size.height))

        style.maxSize = size
        #expect(style.maxWidth == Dimension(points: size.width))
        #expect(style.maxHeight == Dimension(points: size.height))
    }

    #if os(macOS) // exit tests are unavailable on iOS
        // upstream: ASLayoutStyleTests.testReadingInvalidSizeForPreferredSize
        @Test func readingInvalidSizeForPreferredSize() async {
            let style = LayoutStyle()
            _ = style.preferredSize

            await #expect(processExitsWith: .failure) {
                let style = LayoutStyle()
                style.width = Dimension(fraction: 0.5)
                _ = style.preferredSize
            }

            style.width = Dimension(fraction: 0.5)
            style.preferredSize = CGSize(width: 100, height: 100)
            _ = style.preferredSize
            #expect(style.preferredSize == CGSize(width: 100, height: 100))
        }
    #endif

    // upstream: ASLayoutStyleTests.testSettingSizeViaLayoutSize
    @Test func settingSizeViaLayoutSize() {
        let style = LayoutStyle()

        let layoutSize = LayoutSize(width: Dimension(points: 100), height: Dimension(points: 100))

        style.preferredLayoutSize = layoutSize
        #expect(style.width == layoutSize.width)
        #expect(style.height == layoutSize.height)
        #expect(style.preferredLayoutSize.width == layoutSize.width)
        #expect(style.preferredLayoutSize.height == layoutSize.height)

        style.minLayoutSize = layoutSize
        #expect(style.minWidth == layoutSize.width)
        #expect(style.minHeight == layoutSize.height)
        #expect(style.minLayoutSize.width == layoutSize.width)
        #expect(style.minLayoutSize.height == layoutSize.height)

        style.maxLayoutSize = layoutSize
        #expect(style.maxWidth == layoutSize.width)
        #expect(style.maxHeight == layoutSize.height)
        #expect(style.maxLayoutSize.width == layoutSize.width)
        #expect(style.maxLayoutSize.height == layoutSize.height)
    }

    // upstream: ASLayoutStyleTests.testSettingPropertiesWillCallDelegate
    @Test func settingPropertiesWillCallHandler() {
        let recorder = StyleChangeRecorder()
        let style = LayoutStyle { _, property in recorder.record(property: property) }
        #expect(style.width == .auto)
        style.width = Dimension(points: 100)
        #expect(style.width == Dimension(points: 100))
        #expect(recorder.propertyNameChanged == .width)
    }

    // MARK: - New tests

    // new: default values of every option (ASLayoutStyle -init)
    @Test func defaults() {
        let style = LayoutStyle()
        #expect(style.size == ElementSize())
        #expect(style.spacingBefore == 0)
        #expect(style.spacingAfter == 0)
        #expect(style.flexGrow == 0)
        #expect(style.flexShrink == 0)
        #expect(style.flexBasis == .auto)
        #expect(style.alignSelf == .auto)
        #expect(style.ascender == 0)
        #expect(style.descender == 0)
        #expect(style.layoutPosition == .zero)
    }

    // new: each stack / absolute option notifies onChange with its own property, once per change
    @Test func everyPropertyNotifiesOnChangeOnly() {
        let recorder = StyleChangeRecorder()
        let style = LayoutStyle { _, property in recorder.record(property: property) }
        style.spacingBefore = 1
        style.spacingAfter = 2
        style.flexGrow = 1
        style.flexShrink = 1
        style.flexBasis = Dimension(points: 10)
        style.alignSelf = .center
        style.ascender = 3
        style.descender = 4
        style.layoutPosition = CGPoint(x: 1, y: 2)
        style.minWidth = Dimension(points: 1)
        style.maxWidth = Dimension(points: 2)
        style.height = Dimension(points: 3)
        style.minHeight = Dimension(points: 4)
        style.maxHeight = Dimension(points: 5)
        #expect(recorder.allChanges == [
            .spacingBefore, .spacingAfter, .flexGrow, .flexShrink, .flexBasis, .alignSelf, .ascender, .descender,
            .layoutPosition, .minWidth, .maxWidth, .height, .minHeight, .maxHeight,
        ])

        // Setting the same values again reports nothing.
        style.flexGrow = 1
        style.layoutPosition = CGPoint(x: 1, y: 2)
        style.height = Dimension(points: 3)
        #expect(recorder.allChanges.count == 14)
    }

    // new: compound setters report both axes (setPreferredSize: etc.)
    @Test func compoundSettersReportBothAxes() {
        let recorder = StyleChangeRecorder()
        let style = LayoutStyle { _, property in recorder.record(property: property) }
        style.preferredSize = CGSize(width: 10, height: 20)
        style.minSize = CGSize(width: 1, height: 2)
        style.maxLayoutSize = LayoutSize(width: Dimension(fraction: 0.5), height: Dimension(points: 5))
        #expect(recorder.allChanges == [.width, .height, .minWidth, .minHeight, .maxWidth, .maxHeight])
    }

    // new: clearing onChange stops notifications
    @Test func clearingOnChangeStopsNotifications() {
        let recorder = StyleChangeRecorder()
        let style = LayoutStyle { _, property in recorder.record(property: property) }
        #expect(style.onChange != nil)
        style.onChange = nil
        #expect(style.onChange == nil)
        style.width = Dimension(points: 1)
        #expect(recorder.allChanges.isEmpty)
    }

    // new: concurrent writers and readers from many tasks leave a consistent value (thread-safe style)
    @Test func concurrentAccess() async {
        let style = LayoutStyle()
        await withTaskGroup(of: Void.self) { group in
            for i in 0..<100 {
                group.addTask {
                    style.flexGrow = CGFloat(i % 2)
                    style.width = Dimension(points: CGFloat(i))
                    _ = style.size
                    _ = style.preferredSize
                }
            }
        }
        #expect(style.flexGrow == 0 || style.flexGrow == 1)
        #expect(style.width.unit == .points)
    }

    // new: description lists only non-default properties (propertiesForDescription)
    @Test func descriptionMentionsNonDefaultProperties() {
        let style = LayoutStyle()
        style.flexGrow = 2
        #expect(style.description.contains("flexGrow"))
        #expect(!style.description.contains("flexShrink"))
    }

    // new: exact description format (`ASObjectDescriptionMake`: `<Type: %p; key = value; …>`),
    // pinned when the description moved onto KimeCore's `ObjectDescription`
    @Test func descriptionFormat() {
        let style = LayoutStyle()
        let address = "0x" + String(UInt(bitPattern: Unmanaged.passUnretained(style).toOpaque()), radix: 16)
        #expect(style.description == "<LayoutStyle: \(address)>")
        style.width = Dimension(points: 10)
        style.alignSelf = .center
        style.flexGrow = 1
        style.layoutPosition = CGPoint(x: 1.5, y: 2)
        #expect(style.description
            ==
            "<LayoutStyle: \(address); preferredSize = {10pt, Auto}; alignSelf = center; flexGrow = 1.0; layoutPosition = {1.5, 2.0}>")
    }
}
