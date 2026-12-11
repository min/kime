import XCTest

/// Reports `TextContentMetric.lastResult` (the pass of a Markdown content scenario run inside the
/// measured interval; see `TextContentSampler`).
final class TextContentMetric: NSObject, XCTMetric {
    /// Set by the scenario after its pass, before the measurement stops.
    static var lastResult = TextContentResult()

    func copy(with zone: NSZone? = nil) -> Any {
        TextContentMetric()
    }

    func reportMeasurements(
        from startTime: XCTPerformanceMeasurementTimestamp,
        to endTime: XCTPerformanceMeasurementTimestamp
    ) throws -> [XCTPerformanceMeasurement] {
        let result = Self.lastResult
        func measurement(_ id: String, _ name: String, _ value: Int, _ unit: String) -> XCTPerformanceMeasurement {
            XCTPerformanceMeasurement(
                identifier: "dev.kime.bench.text.\(id)",
                displayName: name,
                doubleValue: Double(value),
                unitSymbol: unit,
                polarity: .prefersSmaller
            )
        }
        return [
            measurement("frames", "Sampled Frames", result.frames, "frames"),
            measurement("blankFrames", "Frames With Blank Text", result.framesWithBlankContent, "frames"),
            measurement(
                "unmountedCellFrames",
                "Frames With Unmounted Cells",
                result.framesWithUnmountedCells,
                "frames"
            ),
            measurement("staleFrames", "Frames With Stale Text", result.framesWithStaleContent, "frames"),
            measurement(
                "stretchedFrames",
                "Frames With Stretched Content",
                result.framesWithStretchedContent,
                "frames"
            ),
            measurement("stretchedNodeFrames", "Stretched Node Frames", result.stretchedNodeFrames, "node-frames"),
            measurement("peakStretched", "Stretched Nodes Peak", result.peakStretchedNodes, "nodes"),
            measurement("blankNodeFrames", "Blank Text Node Frames", result.blankNodeFrames, "node-frames"),
            measurement("staleNodeFrames", "Stale Text Node Frames", result.staleNodeFrames, "node-frames"),
            measurement("peakBlank", "Blank Text Nodes Peak", result.peakBlankNodes, "nodes"),
            measurement("peakStale", "Stale Text Nodes Peak", result.peakStaleNodes, "nodes"),
            measurement("missedFrames", "Missed Frames", result.missedFrames, "frames"),
        ]
    }
}
