import ActivityKit
import SwiftUI
import UIKit

/// Draws the Lock Screen card's films (CardFilm): the person's animal at home, from its own simulation
/// and shader and the ones that paint its home (AnimalHome), one film in each of the sky's four lights,
/// into the container the app shares with its widgets. About three megabytes and a few seconds each,
/// once; again when they pick another animal, whose films take the last one's place.
@MainActor
enum CardFilms {
    /// How an animal's film is cut, found with -cardSearch (CardFilmSearch.swift) and by eye.
    struct Cut: Sendable {
        /// Where its loop begins in its flight and how long it is, seconds: where the flight comes back
        /// nearest to itself. It's played in five.
        var from = 14.0, length = 5.0
        /// How fast the land goes by under it, art pixels a second; none, and the land stands still.
        var land = 0.0
        /// How many rows of its home go by, from the foot; or `near`: only what's near (HMPlace.part).
        var rows = 0, near = false
        /// Its own frame's height, art pixels.
        var own = 69
        /// How far the water stands above its line while it swims under it.
        var sink = 0
    }
    static let cuts: [String: Cut] = [
        "wren": Cut(from: 28.958, length: 4.625, land: 34, rows: 200),
        "crow": Cut(from: 32.958, length: 4.833, land: 26, rows: 20),
        "whale": Cut(from: 23.875, length: 5.542, own: 96, sink: 36),
        "dolphin": Cut(from: 18.417, length: 4.542, sink: 34),
        "wolf": Cut(from: 75.625, length: 5, land: 71, near: true),
        "lion": Cut(from: 36.042, length: 5.208, land: 74, rows: 26),
        "bat": Cut(from: 46.958, length: 5.417, land: 40, near: true),
        "corgi": Cut(from: 75.292, length: 4.417, land: 115, near: true),
        // The dolphin's flight and the corgi's, in other skins, so cut where theirs are.
        "orca": Cut(from: 18.417, length: 4.542, sink: 34),
        "piglet": Cut(from: 75.292, length: 4.417, land: 115, near: true),
    ]

    /// What the films on the phone have to match. A change starts the drawing again (RootView).
    struct Need: Equatable { var animal: String, inFront: Bool }

    /// Draws what's missing, the hour's light first. Stops when its task is cancelled, and the next
    /// call goes on from the last part that was whole. Quiet when the container can't be reached (no
    /// App Group), or when Live Activities are off: the card, if any, then has words alone.
    static func renderIfNeeded(for animal: IslandAnimal) async {
        guard ActivityAuthorizationInfo().areActivitiesEnabled, let folder = CardFilm.folder else { return }
        var show = CardFilm.Show(animal: animal.id, columns: columns(across: screenWidth))
        var first = WorldStill.light(at: .now)
        #if DEBUG
        // -worldSky dusk holds the card's sky too.
        if let raw = UserDefaults.standard.string(forKey: "worldSky"), let held = WorldStills.lights.first(where: { $0.moment.rawValue == raw }) {
            first = held.name
            show.light = first
        }
        #endif
        await render(show, of: animal, lights: [first] + WorldStill.lights.filter { $0 != first }, into: folder)
    }

    /// One of the four lights' held skies (WorldStills), its sun and its moon lower down: at noon the sun
    /// was right behind the card's clock.
    static func sky(_ light: String) -> WorldSky? {
        guard var sky = WorldStills.lights.first(where: { $0.name == light })?.moment.sky else { return nil }
        sky.elevation = min(sky.elevation, 17)
        sky.moonAltitude = min(sky.moonAltitude, 24)
        return sky
    }

    /// The card is as wide as the phone, less a margin of 7 points a side at the least.
    static func columns(across width: CGFloat) -> Int {
        min(max(Int(((width - 14) / CardFilm.art).rounded(.up)), 240), 330)
    }
    private static var screenWidth: CGFloat {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        guard let size = scene?.screen.bounds.size else { return 393 }
        return min(size.width, size.height)
    }

    static func render(_ show: CardFilm.Show, of animal: IslandAnimal, lights: [String], into folder: URL) async {
        let files = FileManager.default
        try? files.createDirectory(at: folder, withIntermediateDirectories: true)
        var folder = folder
        var kept = URLResourceValues()
        // The app draws them again on a new phone.
        kept.isExcludedFromBackup = true
        try? folder.setResourceValues(kept)
        if CardFilm.showing(in: folder) != show {
            try? JSONEncoder().encode(show).write(to: folder.appending(path: "show.json"), options: .atomic)
        }
        // Another animal's films, and an older drawing's.
        for old in (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        where old.lastPathComponent != show.name && old.lastPathComponent != "show.json" {
            try? files.removeItem(at: old)
        }
        for light in lights {
            let reel = CardFilm.reel(show, light: light, in: folder), done = reel.appending(path: "done")
            let heavy = reel.appending(path: "heavy")
            guard !files.fileExists(atPath: done.path(percentEncoded: false)), !files.fileExists(atPath: heavy.path(percentEncoded: false)),
                  let sky = sky(light) else { continue }
            try? files.createDirectory(at: reel, withIntermediateDirectories: true)
            let stage = CardStage(animal: animal, columns: show.columns, sky: sky)
            for part in Part.all {
                guard await shoot(part, on: stage, into: reel) else { return }
            }
            // One that iOS would refuse is never used: the card with words alone is better than none.
            try? Data().write(to: heaviest(reel) <= CardFilm.mostBytes ? done : heavy)
        }
    }

    /// The loop, or the landing that leaves from one of its seconds and the rest that follows it.
    enum Part: Equatable {
        case loop, landing(Int)
        static let all = [loop] + (0..<CardFilm.seconds).map(landing)

        /// When each picture is, seconds into the animal's flight, and what it's called.
        func pictures(_ cut: Cut) -> [(name: String, time: Double)] {
            switch self {
            case .loop:
                // It cuts straight back to its beginning: melting one into the other left the animal ragged.
                (0..<CardFilm.loopCount).map { ("loop-" + CardFilm.number($0), cut.from + Double($0) * cut.length / Double(CardFilm.loopCount)) }
            case .landing(let second):
                CardFilm.landTimes.enumerated().map { ("land\(second)-" + CardFilm.number($0), landed(cut)! + $1) }
                    + (0..<CardFilm.restRate * CardFilm.seconds).map {
                        ("rest\(second)-" + CardFilm.number($0), landed(cut)! + Double(CardFilm.landing) + Double($0) / Double(CardFilm.restRate))
                    }
            }
        }

        /// When the answer lands.
        func landed(_ cut: Cut) -> Double? {
            guard case .landing(let second) = self else { return nil }
            return cut.from + Double(second) * cut.length / Double(CardFilm.seconds)
        }
    }

    /// False if it was cancelled on the way. Its last picture is written last.
    private static func shoot(_ part: Part, on stage: CardStage, into reel: URL) async -> Bool {
        let pictures = part.pictures(stage.cut)
        guard let last = pictures.last, !FileManager.default.fileExists(atPath: reel.appending(path: last.name + ".png").path(percentEncoded: false)) else { return true }
        var flat: [[UInt8]] = []
        guard await stage.play(at: pictures.map(\.time), landed: part.landed(stage.cut), each: { _, layers in flat.append(await layers.flat()) }) else { return false }
        // A landing and the rest after it are looped apart, so what stands still is found apart.
        let whole = part == .loop ? flat.count : CardFilm.landTimes.count
        for run in [0..<whole, whole..<flat.count] where !run.isEmpty {
            await save(Array(flat[run]), columns: stage.columns, to: run.map { reel.appending(path: pictures[$0].name + ".png") })
        }
        return true
    }

    /// One run of pictures: the first whole, and in the others only what moves somewhere in the run.
    @concurrent nonisolated private static func save(_ run: [[UInt8]], columns: Int, to files: [URL]) async {
        let still = CardPicture.still(run)
        await withTaskGroup(of: Void.self) { group in
            for k in run.indices.dropLast() {
                group.addTask { try? CardPicture.png(run[k], columns: columns, rows: CardFilm.rows, clear: k == 0 ? nil : still).write(to: files[k], options: .atomic) }
            }
        }
        let k = run.count - 1
        try? CardPicture.png(run[k], columns: columns, rows: CardFilm.rows, clear: k == 0 ? nil : still).write(to: files[k], options: .atomic)
    }

    /// The pictures of the heaviest card this film makes, bytes.
    static func heaviest(_ reel: URL) -> Int {
        func bytes(_ name: String) -> Int {
            (try? reel.appending(path: name + ".png").resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? CardFilm.mostBytes
        }
        let loop = (0..<CardFilm.loopCount).map { bytes("loop-" + CardFilm.number($0)) }
        return (0..<CardFilm.seconds).map { second in
            let first = second * CardFilm.rate - CardFilm.tail + CardFilm.loopCount
            return loop[0] + (0..<CardFilm.tail).reduce(0) { $0 + loop[(first + $1) % loop.count] }
                + CardFilm.landTimes.indices.reduce(0) { $0 + bytes("land\(second)-" + CardFilm.number($1)) }
                + (0..<CardFilm.restRate * CardFilm.seconds).reduce(0) { $0 + bytes("rest\(second)-" + CardFilm.number($1)) }
        }.max() ?? 0
    }
}

/// One animal at home, drawn one pixel to an art pixel.
@MainActor
struct CardStage {
    let animal: IslandAnimal
    /// The card's width, art pixels.
    let columns: Int
    let sky: WorldSky
    let cut: CardFilms.Cut
    private let rows = CardFilm.rows
    /// The animal's own frame is this wide on every phone, so it stands in the same place on each.
    static let frame = 282
    /// How far right this frame's perch is of the one its home was placed by, art pixels, and how many
    /// rows higher it stands: a wide frame gives up rows (IslandPixelLionSim.init).
    private let shift: Int, lost: Int
    private var land: Land?

    init(animal: IslandAnimal, columns: Int, sky: WorldSky) {
        self.animal = animal
        self.columns = columns
        self.sky = sky
        cut = CardFilms.cuts[animal.id] ?? CardFilms.Cut()
        let here = Self.stands(animal, columns: Self.frame, sky: sky), there = Self.stands(animal, columns: 153, sky: sky)
        shift = here.middle - there.middle
        lost = there.foot - here.foot
        if cut.land > 0 {
            let wide = Self.frame + Land.lap
            land = Land(home(step: 0, sunk: 0, part: cut.near ? 2 : 1, columns: wide), columns: wide, rows: rows, band: cut.near ? rows : min(cut.rows, rows))
        }
    }

    /// Runs a fresh simulation, handing over a picture at each time. `landed`: when the answer comes.
    /// False if its task was cancelled on the way.
    func play(at times: [Double], landed: Double? = nil, each: (Int, Layers) async -> Void) async -> Bool {
        let sim = animal.simulation.init(size: SIMD2(Float(Self.frame), Float(cut.own)) * Float(IslandAnimal.art))
        let rate = animal.simulation.rate
        var ticks = 0
        for (i, time) in times.enumerated() {
            let target = Int((time * rate).rounded())
            // A wingbeat's smear passes in one frame of the screen; held for a twelfth of a second it
            // reads as a fault, so the picture is the pose after it.
            while ticks < target || (ticks < target + 6 && smeared(sim.field)) {
                ticks += 1
                let t = Double(ticks) / rate
                sim.step(dt: Float(1 / rate), life: IslandLife(open: Float(t), landed: landed.map { t >= $0 ? Float(t - $0) : -1 } ?? -1))
                // The flight up to the first picture is a minute or so of steps: the app goes on meanwhile.
                if ticks % 60 == 0 { await Task.yield() }
            }
            if Task.isCancelled { return false }
            await each(i, picture(sim.field, step: Int(time * 8), moved: moved(at: time, landed: landed), since: landed.map { time - $0 } ?? -1))
        }
        return true
    }

    /// The crow's and the wren's one-frame poses (their sims' `Pose`; the frame is the field's second float).
    private func smeared(_ field: [Float]) -> Bool {
        let frame = Int(field[1])
        switch animal.id {
        case "crow": return frame >= 0 && frame < 108 && frame % 12 >= 10
        case "wren": return frame >= 0 && frame < 90 && frame % 10 >= 8 || frame == 190 || frame == 222
        default: return false
        }
    }

    /// How far the land has gone by at `time`: a whole number of its lengths in each loop, slowing to a
    /// stop over a second and a half once the answer lands.
    private func moved(at time: Double, landed: Double?) -> Double {
        guard let land else { return 0 }
        let turns = max((cut.land * Double(CardFilm.seconds) / Double(land.length)).rounded(), 1)
        let speed = turns * Double(land.length) / cut.length
        guard let landed, time > landed else { return (time - cut.from) * speed }
        let slowing = 1.5, t = min(time - landed, slowing)
        return (landed - cut.from) * speed + speed * (t - t * t / (2 * slowing))
    }

    /// How far the water still stands above its line: it comes down as the animal leaves it.
    private func sunk(since: Double) -> Int {
        guard cut.sink > 0 else { return 0 }
        let u = min(max((since - 0.1) / 0.9, 0), 1)
        return Int((Double(cut.sink) * (1 - u * u * (3 - 2 * u))).rounded())
    }

    private func picture(_ field: [Float], step: Int, moved: Double, since: Double) -> Layers {
        let spot = animal.home
        // It stands where its home puts it.
        let down = spot.at(columns: columns, rows: rows).y - spot.row - (cut.own - 69) + lost
        let drawing = animal.drawing(field: field, sky: sky, solid: -100, origin: CGPoint(x: 0, y: down), art: 1, setting: .card)
        return Layers(columns: columns, rows: rows, home: home(step: step, sunk: sunk(since: since), part: land == nil ? 0 : 1, columns: columns),
                      land: land, by: Int(moved.rounded(.down)),
                      animal: Self.draw(Rectangle().fill(.black).colorEffect(drawing), columns: columns, rows: rows))
    }

    /// The home alone, as AnimalHome paints it. `part`: which part of it (HMPlace.part).
    private func home(step: Int, sunk: Int, part: Int, columns: Int) -> [UInt8] {
        let spot = animal.home
        // How far under, 0 to 0.9, goes with the part: over a number's point, where there's room for it.
        let under = cut.sink > 0 ? 0.9 * Float(sunk) / Float(cut.sink) : 0
        return Self.draw(Rectangle().fill(.black)
            .colorEffect(Shader(function: ShaderFunction(library: .default, name: "animalHome"), arguments: [
                .float2(Float(columns), Float(rows)), .float(1), .float(Float(step)),
                .float4(Float(sky.elevation), sky.morning ? -1 : 1, sky.morning ? 1 : 0, 0),
                .float4(Float(sky.moonCycle), Float(sky.moonAltitude), sky.moonRising ? -1 : 1, sky.south ? 1 : 0),
                .float4(Float(spot.column + shift), Float(spot.at(columns: columns, rows: rows).y - sunk), Float(part) + under, Float(spot.place.rawValue)),
            ])), columns: columns, rows: rows)
    }

    private static func draw(_ view: some View, columns: Int, rows: Int) -> [UInt8] {
        let renderer = ImageRenderer(content: view.frame(width: CGFloat(columns), height: CGFloat(rows)))
        renderer.scale = 1
        var bytes = [UInt8](repeating: 0, count: columns * rows * 4)
        guard let image = renderer.cgImage else { return bytes }
        bytes.withUnsafeMutableBytes { raw in
            let context = CGContext(data: raw.baseAddress, width: columns, height: rows, bitsPerComponent: 8, bytesPerRow: columns * 4,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            context?.interpolationQuality = .none
            context?.draw(image, in: CGRect(x: 0, y: 0, width: columns, height: rows))
        }
        return bytes
    }

    /// Where the settled animal is in a frame this wide: the mean column of what's lit, and its lowest row.
    private static func stands(_ animal: IslandAnimal, columns: Int, sky: WorldSky) -> (middle: Int, foot: Int) {
        let rows = 69, size = SIMD2(Float(columns), Float(rows)) * Float(IslandAnimal.art)
        let drawing = animal.drawing(field: animal.simulation.settled(size: size), sky: sky, solid: -100, art: 1)
        let bytes = draw(Rectangle().fill(.black).colorEffect(drawing), columns: columns, rows: rows)
        var sum = 0, count = 0, foot = 0
        for p in 0..<columns * rows where Int(bytes[p * 4]) + Int(bytes[p * 4 + 1]) + Int(bytes[p * 4 + 2]) > 150 {
            sum += p % columns; count += 1; foot = p / columns
        }
        return (sum / max(count, 1), foot)
    }

    /// What one picture is made of, from the back: its home, the land going by, and the animal. All
    /// RGBA, premultiplied, from the top left. Putting them together leaves the main thread alone.
    struct Layers: Sendable {
        let columns: Int, rows: Int
        let home: [UInt8]
        let land: Land?
        /// How many art pixels of the land have gone by.
        let by: Int
        let animal: [UInt8]

        @concurrent nonisolated func flat() async -> [UInt8] {
            var whole = home
            if let land {
                for y in 0..<land.rows {
                    for x in 0..<columns {
                        let from = (y * land.length + ((x + by) % land.length + land.length) % land.length) * 4
                        guard land.pixels[from + 3] > 127 else { continue }
                        let to = ((rows - land.rows + y) * columns + x) * 4
                        for c in 0..<4 { whole[to + c] = land.pixels[from + c] }
                    }
                }
            }
            for p in 0..<columns * rows {
                let alpha = Int(animal[p * 4 + 3])
                guard alpha > 0 else { continue }
                for c in 0..<3 { whole[p * 4 + c] = UInt8(min(Int(animal[p * 4 + c]) + Int(whole[p * 4 + c]) * (255 - alpha) / 255, 255)) }
            }
            return whole
        }
    }

    /// The home's land made to repeat: a run of it, `length` columns, whose end meets its beginning.
    struct Land: Sendable {
        /// How many columns its two ends share, to be joined in.
        static let lap = 40
        let pixels: [UInt8]
        let length: Int, rows: Int

        /// From a picture of it, the length that meets itself best, cut along the line where the two
        /// ends differ least. `band`: how many rows of it, from the foot.
        init?(_ place: [UInt8], columns: Int, rows: Int, band: Int) {
            let lap = Self.lap
            var best: (cost: Int, length: Int, line: [Int])?
            place.withUnsafeBufferPointer { place in
                func differ(_ a: Int, _ b: Int) -> Int {
                    abs(Int(place[a]) - Int(place[b])) + abs(Int(place[a + 1]) - Int(place[b + 1]))
                        + abs(Int(place[a + 2]) - Int(place[b + 2])) + abs(Int(place[a + 3]) - Int(place[b + 3]))
                }
                for length in 110...min(230, columns - lap) {
                    // From the band's top row down, the cheapest line through the lap, two columns either way a row.
                    var costs = [Int](), from = [[Int]]()
                    for y in (rows - band)..<rows {
                        var next = (0..<lap).map { differ((y * columns + $0) * 4, (y * columns + $0 + length) * 4) }
                        var back = Array(0..<lap)
                        if !costs.isEmpty {
                            for x in 0..<lap {
                                for k in max(x - 2, 0)...min(x + 2, lap - 1) where costs[k] < costs[back[x]] { back[x] = k }
                                next[x] += costs[back[x]]
                            }
                        }
                        costs = next
                        from.append(back)
                    }
                    guard let end = costs.indices.min(by: { costs[$0] < costs[$1] }), best.map({ costs[end] < $0.cost }) ?? true else { continue }
                    var line = [end]
                    for back in from.dropFirst().reversed() { line.append(back[line.last!]) }
                    best = (costs[end], length, line.reversed())
                }
            }
            guard let best else { return nil }
            var pixels = [UInt8](repeating: 0, count: best.length * band * 4)
            for y in 0..<band {
                for x in 0..<best.length {
                    let source = x < best.line[y] ? x + best.length : x
                    for c in 0..<4 { pixels[(y * best.length + x) * 4 + c] = place[((y + rows - band) * columns + source) * 4 + c] }
                }
            }
            self.pixels = pixels
            length = best.length
            self.rows = band
        }
    }
}
