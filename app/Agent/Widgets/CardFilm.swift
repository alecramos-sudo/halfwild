import SwiftUI
import UIKit

/// The person's animal, moving at home on the Lock Screen while the agent works.
///
/// iOS runs none of our code while a Live Activity is up, so nothing here animates by itself. What
/// does move there by itself is a timer's text, which iOS turns once a second. So the app draws the
/// animal's frames as small pictures (CardFilms), and the card stacks them, each behind a shutter: a
/// timer in a font whose digits are a solid block or nothing (scripts/make_card_clock.py). Each
/// shutter's timer starts a twelfth of a second after the last one's, so they open in turn and the
/// pictures play, twelve a second, with nothing sent from the app or the server.
///
/// The film has three parts: `loop`, five seconds that repeat while it works; `land`, played once
/// when the answer comes; and `rest`, five seconds that repeat after. A landing can start at any whole
/// second of the loop, from exactly where the animal is then, so it never jumps.
///
/// Apple doesn't promise that a timer keeps working this way. If an iOS update breaks it, set `moves`
/// to false: the card keeps its picture, and the picture stands still.
enum CardFilm {
    static let moves = true
    /// Raised when an animal, its home or its cut changes, so every phone draws its films again.
    static let version = 1

    /// Pictures a second, and the loop's length, which the loop font's digits set.
    static let rate = 12, seconds = 5
    static let restRate = 6
    /// How long a landing has, seconds, and when each of its pictures is: twelve a second while the
    /// animal comes down, and six for the last two seconds, while it settles.
    static let landing = 5
    static let landTimes = (0..<3 * rate).map { Double($0) / Double(rate) } + (0..<12).map { 3 + Double($0) / 6 }
    /// How many of the loop's last pictures an answered card still needs: `landing(started:finished:)`
    /// is at most a second and a half away.
    static let tail = rate * 3 / 2
    static var loopCount: Int { rate * seconds }

    /// The card's height in art pixels, and how big one is, points: 160 points, the most iOS gives a card.
    static let rows = 120
    static let art: CGFloat = 4 / 3

    /// iOS refuses a card over about two million bytes, and then there's none on the Lock Screen at
    /// all. Its timers are ten thousand each, and the rest of it a hundred and fifty thousand; this is
    /// what that leaves for the pictures an answered card holds, the most of any, with room to spare.
    static let mostBytes = 800_000

    /// What the app leaves for the card: whose film it is, and how many art pixels wide it's drawn.
    struct Show: Codable, Equatable {
        var animal: String
        var columns: Int
        var version = CardFilm.version
        /// The sky -worldSky holds in the simulator, in place of the hour's.
        var light: String? = nil

        var name: String { "\(animal)-\(columns)-v\(version)" }
    }

    /// The container the app shares with its widgets, beside the world's stills (WorldStill.folder).
    nonisolated static var folder: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Brand.appGroup)?
            .appending(path: "CardFilm", directoryHint: .isDirectory)
    }
    static func showing(in folder: URL) -> Show? {
        guard let data = try? Data(contentsOf: folder.appending(path: "show.json")) else { return nil }
        return try? JSONDecoder().decode(Show.self, from: data)
    }
    /// One film: the animal in one light (WorldStill.lights). Its `done` is written last.
    static func reel(_ show: Show, light: String, in folder: URL) -> URL {
        folder.appending(path: show.name, directoryHint: .isDirectory).appending(path: light, directoryHint: .isDirectory)
    }

    /// The film for a turn, in the light it began in, or nil: the card is then the one with words alone
    /// (TurnLockScreen). A film the app finished after the turn began waits for the next turn, so a
    /// card never changes into another while someone looks at it.
    static func ready(for started: Date, in folder: URL? = folder) -> (show: Show, reel: URL)? {
        guard let folder, let show = showing(in: folder), show.version == version else { return nil }
        let reel = reel(show, light: show.light ?? WorldStill.light(at: started), in: folder)
        let done = reel.appending(path: "done").path(percentEncoded: false)
        guard let finished = try? FileManager.default.attributesOfItem(atPath: done)[.modificationDate] as? Date,
              finished < started else { return nil }
        return (show, reel)
    }

    /// When the landing plays, and which of the loop's seconds it leaves from: the next whole one, at
    /// least half a second on, for the update to reach the card.
    static func landing(started: Date, finished: Date) -> (at: Date, second: Int) {
        let whole = max(finished.timeIntervalSince(started) + 0.5, 0).rounded(.up)
        return (started.addingTimeInterval(whole), Int(whole) % seconds)
    }

    static func picture(_ name: String, _ reel: URL) -> UIImage? {
        UIImage(contentsOfFile: reel.appending(path: name + ".png").path(percentEncoded: false))
    }
    nonisolated static func number(_ k: Int) -> String { String(format: "%03d", k) }
}

/// One shutter, filling its frame: open while its timer reads what its font draws as a block.
private struct Shutter: View {
    enum Kind {
        /// Open for one second in every five, from `start` on.
        case loop
        /// Opens at `start` and stays open.
        case once
    }
    let kind: Kind
    let start: Date
    let size: CGSize

    /// The type is small and drawn up to the frame's size, so each shutter costs iOS a few hundred
    /// pixels rather than a whole card's.
    private static let em: CGFloat = 8

    var body: some View {
        let em = Self.em
        timer
            .font(.custom(kind == .loop ? "CardClockLoop-Regular" : "CardClockStep-Regular", fixedSize: em))
            .lineLimit(1)
            .multilineTextAlignment(.trailing)
            .contentTransition(.identity)
            // The seconds' last digit is the line's last em: only that shows.
            .frame(width: em * 8, height: em, alignment: .trailing)
            .frame(width: em, height: em, alignment: .trailing)
            .clipped()
            .scaleEffect(x: size.width / em * 1.1, y: size.height / em * 1.1)
            .frame(width: size.width, height: size.height)
    }

    private var timer: Text {
        switch kind {
        // Ten seconds early, so every one has started.
        case .loop: Text(timerInterval: start.addingTimeInterval(-10)...Date.distantFuture, countsDown: false)
        // Reads 0:01 at `start`, where it stops.
        case .once: Text(timerInterval: start.addingTimeInterval(-1)...start, countsDown: false)
        }
    }
}

/// The film, at `size` points.
struct CardFilmView: View {
    let reel: URL
    /// When the loop began, and when the answer landed.
    let started: Date
    var finished: Date?
    let size: CGSize

    @Environment(\.isLuminanceReduced) private var dimmed
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if dimmed || reduceMotion || !CardFilm.moves {
                picture(finished == nil ? "loop-000" : "rest0-000")
            } else if let finished {
                answered(at: finished)
            } else {
                loop("loop", from: started, rate: CardFilm.rate)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .accessibilityHidden(true)
    }

    @ViewBuilder private func picture(_ name: String) -> some View {
        if let image = CardFilm.picture(name, reel) {
            Image(uiImage: image)
                .resizable()
                .interpolation(.none)
                .frame(width: size.width, height: size.height)
        }
    }

    /// Later pictures lie over earlier ones and each is open for a second, so the newest one open is
    /// the one seen, and a shutter that turns late leaves the picture before it up. A part's first
    /// picture lies under it whole, for what stands still is only in that one (CardPicture). Only the last
    /// second's would still be open as the loop comes round, over its first: one more shutter
    /// shuts them together.
    private func loop(_ part: String, from start: Date, rate: Int) -> some View {
        let last = rate * (CardFilm.seconds - 1)
        func frame(_ k: Int) -> some View {
            picture("\(part)-\(CardFilm.number(k))")
                .mask { Shutter(kind: .loop, start: start.addingTimeInterval(Double(k) / Double(rate)), size: size) }
        }
        return ZStack {
            picture("\(part)-000")
            ForEach(0..<last, id: \.self) { frame($0) }
            ZStack { ForEach(last..<(last + rate), id: \.self) { frame($0) } }
                .mask { Shutter(kind: .loop, start: start.addingTimeInterval(Double(CardFilm.seconds - 1)), size: size) }
        }
    }

    /// The loop goes on to its next whole second, the landing plays from there, and the rest loops.
    private func answered(at finished: Date) -> some View {
        let (start, second) = CardFilm.landing(started: started, finished: finished)
        let tail = CardFilm.tail, first = second * CardFilm.rate - tail + CardFilm.loopCount
        return ZStack {
            // Of the loop, only what's left to play: the card holds every picture at once.
            picture("loop-000")
            ForEach(0..<tail, id: \.self) { k in
                picture("loop-\(CardFilm.number((first + k) % CardFilm.loopCount))")
                    .mask { Shutter(kind: .once, start: start.addingTimeInterval(Double(k - tail) / Double(CardFilm.rate)), size: size) }
            }
            ForEach(CardFilm.landTimes.indices, id: \.self) { k in
                picture("land\(second)-\(CardFilm.number(k))")
                    .mask { Shutter(kind: .once, start: start.addingTimeInterval(CardFilm.landTimes[k]), size: size) }
            }
            loop("rest\(second)", from: start.addingTimeInterval(Double(CardFilm.landing)), rate: CardFilm.restRate)
                .mask { Shutter(kind: .once, start: start.addingTimeInterval(Double(CardFilm.landing)), size: size) }
        }
    }
}
