// Whether the iPhone's keyboard in a simulator's screenshot shows capitals,
// as it should over an empty composer:
//
//   keyletters <picture.png>               capital | small | unknown
//   keyletters <picture.png> <next.png>    still | moving | unknown
//
// The second form is whether two pictures of one screen show the same: under
// 1 pixel in 2,000 differs, more than a blinking caret changes and less than a
// page still moving does.
//
// Found by shape, not by a stored picture. The top letter row is the first
// line in the picture's lower half with ten light keys on a darker ground.
// Its capitals (QWERTYUIOP) are all as tall as each other; of its small
// letters, w, e, r, u and o are shorter than the rest. "unknown" when there
// is no such row (no keyboard, or a dark one).
//
// Built by run_pair.sh with swiftc.
import CoreGraphics
import Foundation
import ImageIO

func say(_ answer: String) -> Never {
    print(answer)
    exit(0)
}

/// A picture in greys, a byte a pixel.
func greys(_ path: String) -> (width: Int, height: Int, pixels: [UInt8])? {
    guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
    let width = image.width, height = image.height
    var pixels = [UInt8](repeating: 0, count: width * height)
    let drawn = pixels.withUnsafeMutableBytes { bytes -> Bool in
        guard let context = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return true
    }
    return drawn ? (width, height, pixels) : nil
}

let paths = CommandLine.arguments.dropFirst()
guard (1 ... 2).contains(paths.count), let (width, height, pixels) = greys(paths[1]) else { say("unknown") }
if paths.count == 2 {
    guard let next = greys(paths[2]) else { say("unknown") }
    guard next.width == width, next.height == height else { say("moving") }
    let differing = zip(pixels, next.pixels).count { abs(Int($0) - Int($1)) > 16 }
    say(differing * 2000 < pixels.count ? "still" : "moving")
}

/// The keys a line of the picture crosses: runs of near-white as wide as a letter's key.
func keys(_ y: Int) -> [Range<Int>] {
    var runs: [Range<Int>] = [], start: Int?
    for x in 0 ... width {
        let light = x < width && pixels[y * width + x] >= 248
        if light, start == nil { start = x }
        if !light, let from = start {
            if (width / 14 ... width / 10).contains(x - from) { runs.append(from ..< x) }
            start = nil
        }
    }
    return runs
}

guard let top = (height / 2 ..< height).first(where: { keys($0).count == 10 }) else { say("unknown") }
let row = keys(top)
/// The row's bottom: where the ground shows again just inside the first key's left edge.
let edge = row[0].lowerBound + row[0].count / 8
guard let bottom = (top ..< height).first(where: { pixels[$0 * width + edge] < 248 }), bottom - top > width / 20 else { say("unknown") }
/// Each letter's height: the lines of its key with dark in them.
let letters = row.map { key -> Int in
    let lines = (top ..< bottom).filter { y in key.contains { pixels[y * width + $0] < 110 } }
    guard let first = lines.first, let last = lines.last else { return 0 }
    return last - first + 1
}
guard let shortest = letters.min(), let tallest = letters.max(), shortest > 0 else { say("unknown") }
say(shortest * 100 >= tallest * 88 ? "capital" : "small")
