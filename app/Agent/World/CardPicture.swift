import Foundation

/// The files a card's film is kept in (CardFilms): PNGs as small as they go. iOS takes at most about
/// two megabytes for a Live Activity's card, all its pictures and timers together, and shows no card
/// at all for one that's over. Pixel art has few colors, so a picture is one byte a pixel and a table
/// of them, about half of what iOS writes; and what stands still all through a part is in its first
/// picture alone, which lies under the rest, and clear in the others.
enum CardPicture {
    /// The pixels that are the same in all of `pictures` (RGBA).
    nonisolated static func still(_ pictures: [[UInt8]]) -> [Bool] {
        guard let first = pictures.first else { return [] }
        var still = [Bool](repeating: true, count: first.count / 4)
        first.withUnsafeBytes { first in
            let first = first.bindMemory(to: UInt32.self)
            for picture in pictures.dropFirst() {
                picture.withUnsafeBytes { picture in
                    let picture = picture.bindMemory(to: UInt32.self)
                    for p in 0..<still.count where picture[p] != first[p] { still[p] = false }
                }
            }
        }
        return still
    }

    /// `picture` as a PNG, clear where `clear` says so. Its table holds 255 colors: in a picture with
    /// more, shades too near to tell apart become one.
    nonisolated static func png(_ picture: [UInt8], columns: Int, rows: Int, clear: [Bool]? = nil) -> Data {
        // Which color each pixel has, in the order they're met, and how often.
        var numbers = [UInt32: Int](), counts = [Int](), colors = [UInt32]()
        var which = [Int](repeating: -1, count: columns * rows)
        picture.withUnsafeBytes { raw in
            let pixels = raw.bindMemory(to: UInt32.self)
            var last: UInt32 = 0, number = -1
            for p in 0..<which.count where clear?[p] != true {
                if number < 0 || pixels[p] != last {
                    last = pixels[p]
                    if let known = numbers[last] { number = known } else {
                        number = colors.count
                        numbers[last] = number
                        colors.append(last)
                        counts.append(0)
                    }
                }
                which[p] = number
                counts[number] += 1
            }
        }
        // Number 0 is clear, and the rest is the table. Too many colors, and ones a shade apart are one:
        // the commonest of each lot, with lots a bit coarser each time until they fit.
        var kept = Array(colors.indices), place = Array(1...max(colors.count, 1))
        var shift: UInt32 = 0
        while kept.count > 255 {
            shift += 1
            let mask: UInt32 = (0xFF >> shift) << shift
            var lots = [UInt32: Int]()
            kept = []
            for number in colors.indices.sorted(by: { (counts[$0], $1) > (counts[$1], $0) }) {
                let lot = colors[number] & (mask | mask << 8 | mask << 16)
                if lots[lot] == nil { kept.append(number); lots[lot] = kept.count }
                place[number] = lots[lot]!
            }
        }

        var lines = [UInt8]()
        lines.reserveCapacity((columns + 1) * rows)
        for y in 0..<rows {
            lines.append(0)
            for x in 0..<columns {
                let number = which[y * columns + x]
                lines.append(number < 0 ? 0 : UInt8(place[number]))
            }
        }
        var file = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        func add(_ name: String, _ bytes: Data) {
            let body = Data(name.utf8) + bytes
            file += big(UInt32(bytes.count)) + body + big(crc(body))
        }
        // A byte a pixel, from a table.
        add("IHDR", big(UInt32(columns)) + big(UInt32(rows)) + Data([8, 3, 0, 0, 0]))
        add("sRGB", Data([0]))
        add("PLTE", Data([0, 0, 0] + kept.flatMap { number in (0..<3).map { UInt8(colors[number] >> ($0 * 8) & 255) } }))
        add("tRNS", Data([0]))
        // NSData's zlib is the packed bytes alone; the format wants a head on them and a sum after.
        let packed = (try? (Data(lines) as NSData).compressed(using: .zlib) as Data) ?? Data()
        add("IDAT", Data([0x78, 0x9C]) + packed + big(adler(lines)))
        add("IEND", Data())
        return file
    }

    nonisolated private static func big(_ number: UInt32) -> Data {
        Data((0..<4).map { UInt8(number >> (24 - $0 * 8) & 255) })
    }
    nonisolated private static func adler(_ bytes: [UInt8]) -> UInt32 {
        var a: UInt32 = 1, b: UInt32 = 0
        for byte in bytes { a = (a + UInt32(byte)) % 65521; b = (b + a) % 65521 }
        return b << 16 | a
    }
    nonisolated private static let table: [UInt32] = (0..<256).map { n in
        (0..<8).reduce(UInt32(n)) { c, _ in c & 1 == 1 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
    }
    nonisolated private static func crc(_ bytes: Data) -> UInt32 {
        ~bytes.reduce(~0) { table[Int(($0 ^ UInt32($1)) & 255)] ^ ($0 >> 8) }
    }
}
