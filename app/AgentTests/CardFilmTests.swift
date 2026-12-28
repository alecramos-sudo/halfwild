import Foundation
import Testing
import UIKit
@testable import Agent

/// The Lock Screen card's film: which one a turn gets, when it lands, and what the app draws for it.
struct CardFilmTests {
    private let began = Date(timeIntervalSinceReferenceDate: 800_000_000)

    /// A folder with a film finished at `done`, or one still being drawn.
    private func folder(_ show: CardFilm.Show, lights: [String] = WorldStill.lights, done: Date?) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "film-\(UUID().uuidString)", directoryHint: .isDirectory)
        for light in lights {
            let reel = CardFilm.reel(show, light: light, in: folder)
            try FileManager.default.createDirectory(at: reel, withIntermediateDirectories: true)
            guard let done else { continue }
            let file = reel.appending(path: "done").path(percentEncoded: false)
            FileManager.default.createFile(atPath: file, contents: nil, attributes: [.modificationDate: done])
        }
        try JSONEncoder().encode(show).write(to: folder.appending(path: "show.json"))
        return folder
    }

    @Test func aTurnGetsTheFilmForItsHour() throws {
        let show = CardFilm.Show(animal: "crow", columns: 291)
        let folder = try folder(show, done: began.addingTimeInterval(-60))
        defer { try? FileManager.default.removeItem(at: folder) }
        let film = try #require(CardFilm.ready(for: began, in: folder))
        #expect(film.show == show)
        #expect(film.reel.lastPathComponent == WorldStill.light(at: began))
    }

    /// Else the card would change into another while someone looks at it.
    @Test func aFilmFinishedAfterTheTurnBeganWaits() throws {
        let folder = try folder(CardFilm.Show(animal: "crow", columns: 291), done: began.addingTimeInterval(5))
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(CardFilm.ready(for: began, in: folder) == nil)
        #expect(CardFilm.ready(for: began.addingTimeInterval(6), in: folder) != nil)
    }

    @Test func withNoWholeFilmTheCardHasWordsAlone() throws {
        #expect(CardFilm.ready(for: began, in: nil) == nil)
        #expect(CardFilm.ready(for: began, in: FileManager.default.temporaryDirectory.appending(path: "none")) == nil)
        let half = try folder(CardFilm.Show(animal: "crow", columns: 291), done: nil)
        let old = try folder(CardFilm.Show(animal: "crow", columns: 291, version: CardFilm.version - 1), done: began.addingTimeInterval(-60))
        defer { for folder in [half, old] { try? FileManager.default.removeItem(at: folder) } }
        #expect(CardFilm.ready(for: began, in: half) == nil)
        #expect(CardFilm.ready(for: began, in: old) == nil)
    }

    /// It leaves the loop on a whole second, never before the update can have reached the card.
    @Test(arguments: [0.0, 0.4, 0.5, 0.51, 3.2, 12.5, 61.9]) func itLandsOnAWholeSecond(after: Double) {
        let (at, second) = CardFilm.landing(started: began, finished: began.addingTimeInterval(after))
        let into = at.timeIntervalSince(began)
        #expect(into == into.rounded())
        #expect(into >= after + 0.5 && into < after + 1.5)
        #expect(second == Int(into) % CardFilm.seconds)
    }

    /// Two clocks apart: an answer dated before its question lands at once.
    @Test func anAnswerBeforeItsQuestionStillLands() {
        #expect(CardFilm.landing(started: began, finished: began.addingTimeInterval(-9)) == (began, 0))
    }

    @MainActor @Test func everyAnimalHasItsCut() {
        #expect(Set(CardFilms.cuts.keys) == Set(IslandAnimal.all.map(\.id)))
        #expect(WorldStills.lights.map(\.name) == WorldStill.lights)
        // Four seconds to six, played in five.
        for cut in CardFilms.cuts.values { #expect((4...6).contains(cut.length)) }
    }

    /// A loop, and for each of its seconds a landing and a rest, each picture with a name of its own.
    @MainActor @Test func aFilmIsWhole() {
        let names = CardFilms.Part.all.flatMap { $0.pictures(CardFilms.Cut()) }.map(\.name)
        #expect(names.count == 60 + 5 * (48 + 30))
        #expect(Set(names).count == names.count)
        #expect(names.contains("loop-059") && names.contains("land4-047") && names.contains("rest0-029"))
    }

    @MainActor @Test(arguments: [(375.0, 271), (402, 291), (440, 320), (1024, 330)]) func itIsAsWideAsThePhone(points: Double, columns: Int) {
        #expect(CardFilms.columns(across: points) == columns)
    }

    /// The loop's end runs on into its beginning: with the land under it, what's there after a whole loop
    /// is what was there at its start, and the join is no bigger a step than others in it are.
    @MainActor @Test(arguments: IslandAnimal.all.map(\.id)) func itsLoopComesBack(id: String) async {
        let stage = CardStage(animal: .named(id), columns: CardStage.frame, sky: .Moment.dusk.sky)
        var pictures: [[UInt8]] = []
        let times = CardFilms.Part.loop.pictures(stage.cut).map(\.time)
        #expect(await stage.play(at: times) { _, layers in pictures.append(await layers.flat()) })
        #expect(pictures.count == CardFilm.loopCount)
        #expect(pictures.allSatisfy { $0.count == CardStage.frame * CardFilm.rows * 4 })
        func step(_ a: [UInt8], _ b: [UInt8]) -> Int { stride(from: 0, to: a.count, by: 4).reduce(0) { $0 + abs(Int(a[$1]) - Int(b[$1])) } }
        let steps = (1..<pictures.count).map { step(pictures[$0 - 1], pictures[$0]) }
        #expect(steps.contains { $0 > 0 })
        let join = step(pictures[pictures.count - 1], pictures[0])
        #expect(join <= steps.max()! * 3 / 2, "\(id) jumps \(join) at its join; its biggest other step is \(steps.max()!)")
    }

    /// One light drawn into an empty folder: every picture and then `done`, and the last animal's gone.
    @MainActor @Test func theAppDrawsAFilm() async throws {
        let folder = try folder(CardFilm.Show(animal: "crow", columns: 291), done: began)
        defer { try? FileManager.default.removeItem(at: folder) }
        let show = CardFilm.Show(animal: "wren", columns: 291)
        await CardFilms.render(show, of: .wren, lights: ["dusk"], into: folder)
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))
        #expect(Set(files) == [show.name, "show.json"])
        let reel = CardFilm.reel(show, light: "dusk", in: folder)
        #expect(try FileManager.default.contentsOfDirectory(atPath: reel.path(percentEncoded: false)).count == 451)
        let picture = try #require(CardFilm.picture("land3-020", reel))
        #expect(picture.size == CGSize(width: 291, height: CardFilm.rows))
    }

    /// iOS shows no card at all for one that's too heavy, so each animal's has to fit, on the widest
    /// phone and in all four lights.
    @MainActor @Test(arguments: IslandAnimal.all.map(\.id)) func iOSTakesItsCard(id: String) async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "film-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let show = CardFilm.Show(animal: id, columns: 330)
        await CardFilms.render(show, of: .named(id), lights: WorldStill.lights, into: folder)
        for light in WorldStill.lights {
            let reel = CardFilm.reel(show, light: light, in: folder), bytes = CardFilms.heaviest(reel)
            #expect(bytes > 0 && bytes <= CardFilm.mostBytes, "\(id)'s answered card at \(light) holds \(bytes) bytes of pictures")
            #expect(FileManager.default.fileExists(atPath: reel.appending(path: "done").path(percentEncoded: false)))
        }
    }

    /// What's in the file is the picture: every pixel that isn't left clear, its color to a few steps in
    /// the most colorful of them, and exactly in the rest.
    @Test(arguments: [(200, 0), (600, 15)]) func aPictureComesBack(colors: Int, off: Int) throws {
        let columns = 80, rows = 50
        var picture = [UInt8]()
        for p in 0..<columns * rows {
            let color = p % colors
            picture += [UInt8(color % 40 * 6), UInt8(color / 40 * 2), UInt8(color % 7 * 30), 255]
        }
        let clear = (0..<columns * rows).map { $0 % 3 == 0 }
        let image = try #require(UIImage(data: CardPicture.png(picture, columns: columns, rows: rows, clear: clear))?.cgImage)
        #expect(image.width == columns && image.height == rows)
        var back = [UInt8](repeating: 0, count: picture.count)
        back.withUnsafeMutableBytes { raw in
            CGContext(data: raw.baseAddress, width: columns, height: rows, bitsPerComponent: 8, bytesPerRow: columns * 4,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?
                .draw(image, in: CGRect(x: 0, y: 0, width: columns, height: rows))
        }
        for p in 0..<columns * rows {
            #expect(back[p * 4 + 3] == (clear[p] ? 0 : 255))
            if !clear[p] { for c in 0..<3 { #expect(abs(Int(back[p * 4 + c]) - Int(picture[p * 4 + c])) <= off) } }
        }
    }

    /// Only what's the same in every picture stands still.
    @Test func whatStandsStillIsFound() {
        let a: [UInt8] = [1, 2, 3, 255, 9, 9, 9, 255, 5, 5, 5, 255], b: [UInt8] = [1, 2, 3, 255, 9, 8, 9, 255, 5, 5, 5, 255]
        #expect(CardPicture.still([a, b, a]) == [true, false, true])
    }

    /// Left on the way, it says so, and the card goes on without it.
    @MainActor @Test func aFilmLeftHalfwayIsNotDone() async {
        let folder = FileManager.default.temporaryDirectory.appending(path: "film-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let show = CardFilm.Show(animal: "wren", columns: 291)
        let drawing = Task { @MainActor in await CardFilms.render(show, of: .wren, lights: ["dusk"], into: folder) }
        try? await Task.sleep(for: .milliseconds(300))
        drawing.cancel()
        await drawing.value
        #expect(CardFilm.showing(in: folder) == show)
        #expect(!FileManager.default.fileExists(atPath: CardFilm.reel(show, light: "dusk", in: folder).appending(path: "done").path(percentEncoded: false)))
    }
}
