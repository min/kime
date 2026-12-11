import CoreGraphics
import Foundation
import ImageIO

struct RGBA: Hashable { var r, g, b, a: UInt8 }

let namedColours: [(String, Double, Double, Double)] = [
    ("black", 0, 0, 0), ("darkGray", 1.0 / 3, 1.0 / 3, 1.0 / 3), ("lightGray", 2.0 / 3, 2.0 / 3, 2.0 / 3),
    ("white", 1, 1, 1), ("gray", 0.5, 0.5, 0.5), ("red", 1, 0, 0), ("green", 0, 1, 0), ("blue", 0, 0, 1),
    ("cyan", 0, 1, 1), ("yellow", 1, 1, 0), ("magenta", 1, 0, 1), ("orange", 1, 0.5, 0),
    ("purple", 0.5, 0, 0.5), ("brown", 0.6, 0.4, 0.2),
]

func colourName(_ c: RGBA) -> String {
    let r = Double(c.r) / 255, g = Double(c.g) / 255, b = Double(c.b) / 255
    var best = ("?", Double.infinity)
    for (n, nr, ng, nb) in namedColours {
        let d = (r - nr) * (r - nr) + (g - ng) * (g - ng) + (b - nb) * (b - nb)
        if d < best.1 {
            best = (n, d)
        }
    }
    return best.1 < 0.05 ? best.0 : "?"
}

func fmt(_ v: Double) -> String {
    let r = (v * 1000).rounded() / 1000
    if r == r.rounded() {
        return String(Int(r))
    }
    var s = String(format: "%.3f", r)
    while s.hasSuffix("0") {
        s.removeLast()
    }
    return s
}

func scale(of url: URL) -> Int {
    let n = url.deletingPathExtension().lastPathComponent
    if n.hasSuffix("@3x") {
        return 3
    }
    if n.hasSuffix("@2x") {
        return 2
    }
    return 1
}

func report(_ url: URL) {
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
        print("\(url.lastPathComponent): cannot read")
        return
    }
    let w = image.width, h = image.height, s = scale(of: url)
    var data = [UInt8](repeating: 0, count: w * h * 4)
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    data.withUnsafeMutableBytes { buf in
        let ctx = CGContext(
            data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    }
    /// Row 0 of the bitmap context buffer is the top row of the image.
    func px(_ x: Int, _ y: Int) -> RGBA {
        let i = (y * w + x) * 4
        return RGBA(r: data[i], g: data[i + 1], b: data[i + 2], a: data[i + 3])
    }
    let d = Double(s)
    print(
        "\(url.deletingPathExtension().lastPathComponent)  size=\(fmt(Double(w) / d))x\(fmt(Double(h) / d)) pt (\(w)x\(h) px)"
    )
    var seen = [Bool](repeating: false, count: w * h)
    var found = 0
    for y in 0..<h {
        for x in 0..<w where !seen[y * w + x] {
            let c = px(x, y)
            seen[y * w + x] = true
            if c.a < 250 {
                continue
            }
            var stack = [(x, y)]
            var count = 0, minX = x, maxX = x, minY = y, maxY = y
            while let (cx, cy) = stack.popLast() {
                count += 1
                minX = min(minX, cx); maxX = max(maxX, cx); minY = min(minY, cy); maxY = max(maxY, cy)
                for (nx, ny) in [(cx + 1, cy), (cx - 1, cy), (cx, cy + 1), (cx, cy - 1)]
                    where nx >= 0 && ny >= 0 && nx < w && ny < h && !seen[ny * w + nx] && px(nx, ny) == c {
                    seen[ny * w + nx] = true
                    stack.append((nx, ny))
                }
            }
            guard count >= 4 else { continue }
            found += 1
            let bw = maxX - minX + 1, bh = maxY - minY + 1
            let fill = Double(count) / Double(bw * bh)
            let hex = String(format: "#%02x%02x%02x", c.r, c.g, c.b)
            let n = colourName(c).padding(toLength: 9, withPad: " ", startingAt: 0)
            print(
                "  \(n) \(hex)  x=\(fmt(Double(minX) / d)) y=\(fmt(Double(minY) / d)) w=\(fmt(Double(bw) / d)) h=\(fmt(Double(bh) / d))  fill=\(String(format: "%.3f", fill))"
            )
        }
    }
    if found == 0 {
        print("  (no opaque regions)")
    }
}

let args = Array(CommandLine.arguments.dropFirst())
let root = URL(fileURLWithPath: "Tests/KimeTestSupport/Fixtures/ReferenceImages_64", isDirectory: true)
if args.first == "--file", args.count == 2 {
    report(URL(fileURLWithPath: args[1]))
} else if args.count == 2 {
    let dir = root.appendingPathComponent(args[0])
    let candidates = ["@3x", "@2x", ""].map { dir.appendingPathComponent("\(args[1])\($0).png") }
    guard let url = candidates.first(where: { FileManager.default.fileExists(atPath: $0.path) }) else {
        print("no reference image for \(args[0])/\(args[1])")
        exit(1)
    }
    report(url)
} else if args.count == 1 {
    let dir = root.appendingPathComponent(args[0])
    let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
    for url in files.filter({ $0.pathExtension == "png" }).sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
        report(url)
    }
} else {
    print("usage: swift extract-boxes.swift <Suite> [<name>] | --file <png>")
    exit(2)
}
