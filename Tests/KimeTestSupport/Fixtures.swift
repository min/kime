import Foundation

/// Access to the fixtures copied from upstream Texture's `Tests/` directory.
public enum Fixtures {
    /// Root of the copied fixtures inside this module's resource bundle.
    public static var root: URL {
        Bundle.module.resourceURL!.appendingPathComponent("Fixtures", isDirectory: true)
    }

    /// Upstream snapshot reference image, e.g.
    /// `referenceImage(suite: "ASStackLayoutSpecSnapshotTests", name: "testAlignedCenter")`.
    ///
    /// `name` is the upstream file name without the `@3x.png` / `@2x.png` suffix
    /// (so it includes any `_identifier` part). Returns `nil` when no such image exists.
    public static func referenceImage(suite: String, name: String) -> URL? {
        let directory = root
            .appendingPathComponent("ReferenceImages_64", isDirectory: true)
            .appendingPathComponent(suite, isDirectory: true)
        for scale in ["@3x", "@2x", ""] {
            let url = directory.appendingPathComponent("\(name)\(scale).png")
            if FileManager.default.fileExists(atPath: url.path) {
                return url
            }
        }
        return nil
    }

    /// File from upstream `Tests/TestResources`, e.g. `resource("logo-square.png")`.
    public static func resource(_ name: String) -> URL {
        root
            .appendingPathComponent("TestResources", isDirectory: true)
            .appendingPathComponent(name)
    }
}
