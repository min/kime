import Foundation

/// Renders a parent and its children as an ascii-art box, for debugging.
public enum AsciiArtBoxCreator {
    private static let debugBoxPadding = 2

    /// Children side by side:
    ///
    ///     ------------StackLayout-----------
    ///     |  TextNode  TextNode  TextNode  |
    ///     ----------------------------------------
    public static func horizontalBoxString(children: [String], parent: String) -> String {
        if children.isEmpty {
            return parent
        }

        // Split the children into lines.
        let splitChildren = children.map { $0.components(separatedBy: "\n") }
        let lineCountPerChild = splitChildren.map(\.count).max() ?? 0

        var childrenLines: [[String]] = []
        for childLines in splitChildren {
            var lines = childLines
            let missing = lineCountPerChild - lines.count
            let topPadding = (missing + 1) / 2 // ceil(missing / 2)
            let bottomPadding = missing / 2
            let blank = String(repeating: " ", count: length(lines[0]))
            lines.insert(contentsOf: Array(repeating: blank, count: topPadding), at: 0)
            lines.append(contentsOf: Array(repeating: blank, count: bottomPadding))
            childrenLines.append(lines)
        }

        let padding = String(repeating: " ", count: debugBoxPadding)
        var concatenatedLines: [String] = []
        for index in 0..<lineCountPerChild {
            var line = "|" + padding
            for childLines in childrenLines {
                line += childLines[index] + padding
            }
            line += "|"
            concatenatedLines.append(line)
        }

        // Surround the lines in a box.
        let totalLineLength = length(concatenatedLines[0])
        if totalLineLength < length(parent) {
            let difference = length(parent) + 2 * debugBoxPadding - totalLineLength
            let leftPadding = (difference + 1) / 2
            let rightPadding = difference / 2
            let leftString = "|" + String(repeating: " ", count: leftPadding)
            let rightString = String(repeating: " ", count: rightPadding) + "|"
            // Replace the first and the last "|" of each line.
            concatenatedLines = concatenatedLines.map { line in
                leftString + line.dropFirst().dropLast() + rightString
            }
        }
        return appendTopAndBottom(to: concatenatedLines, parent: parent).joined(separator: "\n")
    }

    /// Children stacked:
    ///
    ///     --StackLayout--
    ///     |     TextNode    |
    ///     |     TextNode    |
    ///     ---------------------
    public static func verticalBoxString(children: [String], parent: String) -> String {
        if children.isEmpty {
            return parent
        }

        let splitChildren = children.map { $0.components(separatedBy: "\n") }
        let maxChildLength = splitChildren.map { length($0[0]) }.max() ?? 0

        var rightPadding = 0
        var leftPadding = 0
        if maxChildLength < length(parent) {
            let difference = length(parent) + 2 * debugBoxPadding - maxChildLength
            leftPadding = (difference + 1) / 2
            rightPadding = difference / 2
        }

        let rightPaddingString = String(repeating: " ", count: rightPadding + debugBoxPadding)
        let leftPaddingString = String(repeating: " ", count: leftPadding + debugBoxPadding)

        var childrenLines: [String] = []
        for lines in splitChildren {
            let missing = maxChildLength - length(lines[0])
            let leftLinePadding = (missing + 1) / 2
            let rightLinePadding = missing / 2
            for line in lines {
                let right = String(repeating: " ", count: rightLinePadding) + rightPaddingString + "|"
                let left = "|" + String(repeating: " ", count: leftLinePadding) + leftPaddingString
                childrenLines.append(left + line + right)
            }
        }
        return appendTopAndBottom(to: childrenLines, parent: parent).joined(separator: "\n")
    }

    private static func appendTopAndBottom(to boxStrings: [String], parent: String) -> [String] {
        var boxStrings = boxStrings
        let totalLineLength = length(boxStrings[0])
        boxStrings.append(String(repeating: "-", count: totalLineLength))
        let difference = max(0, totalLineLength - length(parent))
        let leftPadding = (difference + 1) / 2
        let rightPadding = difference / 2
        let topLine = String(repeating: "-", count: leftPadding) + parent + String(repeating: "-", count: rightPadding)
        boxStrings.insert(topLine, at: 0)
        return boxStrings
    }

    /// `NSString.length`: UTF-16 code units.
    private static func length(_ string: some StringProtocol) -> Int {
        string.utf16.count
    }
}
