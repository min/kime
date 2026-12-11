import CoreText
import KimeCore
import UIKit

public extension NSParagraphStyle {
    /// A paragraph style with the settings of a CoreText paragraph style.
    static func make(ctParagraphStyle: CTParagraphStyle) -> NSParagraphStyle {
        let result = NSParagraphStyle.default.mutableCopy() as! NSMutableParagraphStyle

        func value<T>(_ specifier: CTParagraphStyleSpecifier, _ initial: T) -> T? {
            var value = initial
            let found = withUnsafeMutableBytes(of: &value) { buffer in
                CTParagraphStyleGetValueForSpecifier(ctParagraphStyle, specifier, buffer.count, buffer.baseAddress!)
            }
            return found ? value : nil
        }

        if let v = value(.lineSpacingAdjustment, CGFloat(0)) {
            result.lineSpacing = v
        }
        if let v = value(.paragraphSpacing, CGFloat(0)) {
            result.paragraphSpacing = v
        }
        if let v = value(.alignment, CTTextAlignment.natural) {
            result.alignment = NSTextAlignment(v)
        }
        if let v = value(.firstLineHeadIndent, CGFloat(0)) {
            result.firstLineHeadIndent = v
        }
        if let v = value(.headIndent, CGFloat(0)) {
            result.headIndent = v
        }
        if let v = value(.tailIndent, CGFloat(0)) {
            result.tailIndent = v
        }
        if let v = value(.lineBreakMode, CTLineBreakMode.byWordWrapping),
           let mode = NSLineBreakMode(rawValue: Int(v.rawValue)) {
            result.lineBreakMode = mode
        }
        if let v = value(.minimumLineHeight, CGFloat(0)) {
            result.minimumLineHeight = v
        }
        if let v = value(.maximumLineHeight, CGFloat(0)) {
            result.maximumLineHeight = v
        }
        if let v = value(.baseWritingDirection, CTWritingDirection.natural),
           let direction = NSWritingDirection(rawValue: Int(v.rawValue)) {
            result.baseWritingDirection = direction
        }
        if let v = value(.lineHeightMultiple, CGFloat(0)) {
            result.lineHeightMultiple = v
        }
        if let v = value(.paragraphSpacingBefore, CGFloat(0)) {
            result.paragraphSpacingBefore = v
        }

        var tabStopsRef: Unmanaged<CFArray>?
        let hasTabStops = withUnsafeMutableBytes(of: &tabStopsRef) { buffer in
            CTParagraphStyleGetValueForSpecifier(ctParagraphStyle, .tabStops, buffer.count, buffer.baseAddress!)
        }
        if hasTabStops, let array = tabStopsRef?.takeUnretainedValue() as? [CTTextTab], !array.isEmpty {
            result.tabStops = array.map { tab in
                NSTextTab(
                    textAlignment: NSTextAlignment(CTTextTabGetAlignment(tab)),
                    location: CTTextTabGetLocation(tab),
                    options: (CTTextTabGetOptions(tab) as? [NSTextTab.OptionKey: Any]) ?? [:]
                )
            }
        }
        if let v = value(.defaultTabInterval, CGFloat(0)) {
            result.defaultTabInterval = v
        }
        return result
    }

    /// The equivalent CoreText paragraph style.
    func makeCTParagraphStyle() -> CTParagraphStyle {
        let tabs: [CTTextTab] = tabStops.map { tab in
            CTTextTabCreate(CTTextAlignment(tab.alignment), Double(tab.location), tab.options as CFDictionary)
        }
        let tabArray: CFArray = tabs as CFArray

        // Each setting's value lives in its own 16-byte slot of one scratch buffer while the style is created.
        let slotSize = 16
        let maxSettings = 14
        let storage = UnsafeMutableRawPointer.allocate(byteCount: slotSize * maxSettings, alignment: 16)
        defer { storage.deallocate() }
        var settings: [CTParagraphStyleSetting] = []
        func add<T>(_ spec: CTParagraphStyleSpecifier, _ value: T) {
            let slot = storage + settings.count * slotSize
            slot.initializeMemory(as: T.self, to: value)
            settings.append(CTParagraphStyleSetting(spec: spec, valueSize: MemoryLayout<T>.size, value: slot))
        }

        add(.lineSpacingAdjustment, lineSpacing)
        add(.paragraphSpacing, paragraphSpacing)
        add(.alignment, CTTextAlignment(alignment))
        add(.firstLineHeadIndent, firstLineHeadIndent)
        add(.headIndent, headIndent)
        add(.tailIndent, tailIndent)
        add(.lineBreakMode, CTLineBreakMode(rawValue: UInt8(lineBreakMode.rawValue)) ?? .byWordWrapping)
        add(.minimumLineHeight, minimumLineHeight)
        add(.maximumLineHeight, maximumLineHeight)
        add(.baseWritingDirection, CTWritingDirection(rawValue: Int8(baseWritingDirection.rawValue)) ?? .natural)
        add(.lineHeightMultiple, lineHeightMultiple)
        add(.paragraphSpacingBefore, paragraphSpacingBefore)
        add(.defaultTabInterval, defaultTabInterval)
        return withExtendedLifetime(tabArray) {
            if !tabs.isEmpty {
                // The setting holds the CFArray reference itself; the array stays alive until the style is created.
                add(.tabStops, Unmanaged.passUnretained(tabArray))
            }
            return CTParagraphStyleCreate(settings, settings.count)
        }
    }
}
