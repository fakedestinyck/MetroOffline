import CoreGraphics
import Foundation
import ImageIO

// Read the original simctl PNGs. The 27.2 Duo simulator reports a 3x, 951 pt inner screen.
struct Screen {
    let width, height: Int
    let pixels: [UInt32]

    init(_ path: String) {
        let url = URL(filePath: path) as CFURL
        let source = CGImageSourceCreateWithURL(url, nil)!
        let image = CGImageSourceCreateImageAtIndex(source, 0, nil)!
        let w = image.width, h = image.height
        width = w
        height = h
        var buffer = [UInt32](repeating: 0, count: w*h)
        buffer.withUnsafeMutableBytes { bytes in
            let info = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue
            let context = CGContext(data: bytes.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                    bytesPerRow: w*4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: info)!
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        pixels = buffer
    }

    func checkHinge(vertical: Bool) -> Bool {
        let length = vertical ? width : height
        precondition(length == 2853)
        // The native 80 pt exclusion starts at 435 2/3 pt. Omit the antialiased borders.
        let stripe = 1310..<1544
        var colors = Set<UInt32>()
        for d in stripe {
            for k in 0..<(vertical ? height : width) {
                colors.insert(pixels[vertical ? k*width + d : d*width + k] & 0xffffff)
            }
        }
        let hex = colors.prefix(6).map { String(format: "%06X", $0) }
        print("Hinge \(vertical ? "book" : "tabletop") \(stripe.count) px × \(vertical ? height : width) px, \(colors.count) colors \(hex)")
        return colors == [0xF3F2EE]
    }

    func checkPalette(_ pairs: [UInt32: UInt32], dark: Bool) -> Bool {
        // Only scan the panel. Require ink inside the badge, with its background on both sides.
        var badges = pairs
        var surfaces: Set<UInt32> = dark ? [0x13161B, 0x1B1F26, 0xF3F5F8] : [0xF9F9F8, 0xFFFFFF, 0x121417]
        for y in 0..<height {
            for x in width/2..<(width-270) {
                let i = y*width+x
                let color = pixels[i] & 0xffffff
                surfaces.remove(color)
                if let ink = badges[color],
                   let stroke = (1...8).first(where: { pixels[i+$0] & 0xffffff == ink }),
                   (1...16).contains(where: { pixels[i+stroke+$0] & 0xffffff == color }) {
                    badges.removeValue(forKey: color)
                }
            }
            if badges.isEmpty && surfaces.isEmpty { break }
        }
        let missing = surfaces.union(badges.keys).sorted().map { String(format: "%06X", $0) }
        print("Panel \(dark ? "dark" : "light") glyph pairs \(pairs.count-badges.count)/\(pairs.count), missing colors \(missing)")
        return missing.isEmpty
    }

    func compare(_ other: Screen, yRange: Range<Int>, label: String, tolerance: Int = 0) -> Bool {
        precondition(width == 1398 && height == 2034 && other.width == width && other.height == height)
        // Only app content. Exclude the operating system's trailing clock/status area.
        var difference = 0, maximum = 0
        for y in yRange {
            for x in 0..<1146 where pixels[y*width+x] != other.pixels[y*width+x] {
                let a = pixels[y*width+x], b = other.pixels[y*width+x]
                difference += 1
                for bit in [0, 8, 16] {
                    maximum = max(maximum, abs(Int((a >> bit) & 255) - Int((b >> bit) & 255)))
                }
            }
        }
        print("\(label) \(difference) changed pixels of \(yRange.count * 1146), max channel delta \(maximum)/255")
        return maximum <= tolerance
    }
}

let files = CommandLine.arguments.dropFirst().map { $0 }
precondition(files.count == 8, "Pass book, tabletop, start, restored, scrolled, returned, light and dark PNGs")
let book = Screen(files[0]).checkHinge(vertical: true)
let table = Screen(files[1]).checkHinge(vertical: false)
// Subpixel resampling on scene migration can alter antialiasing by one or two sRGB levels.
let map = Screen(files[2]).compare(Screen(files[3]), yRange: 0..<735, label: "Closed map", tolerance: 2)
let panel = Screen(files[4]).compare(Screen(files[5]), yRange: 801..<1900, label: "Scrolled planner")
let spec = try String(contentsOfFile: "DesignReferences/DESIGN_SYSTEM.md", encoding: .utf8)
let rows = spec.split(separator: "\n").filter { $0.hasPrefix("| **") && $0.contains("号线**") }
let colors = rows.flatMap { $0.split(separator: "#").dropFirst().compactMap { UInt32($0.prefix(6), radix: 16) } }
precondition(colors.count == 40)
let pairs = Dictionary(uniqueKeysWithValues: stride(from: 0, to: colors.count, by: 2).map { (colors[$0], colors[$0+1]) })
let light = Screen(files[6]).checkPalette(pairs, dark: false)
let dark = Screen(files[7]).checkPalette(pairs, dark: true)
if !book || !table || !map || !panel || !light || !dark { exit(1) }
