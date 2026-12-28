#if DEBUG
import Foundation

/// -cardSearch YES, with -islandAnimal <id>: prints where that animal's flight best comes back to itself
/// about five seconds later, for its line in CardFilms.cuts. -cardSearchFor 100 looks through more of it.
@MainActor
enum CardFilmSearch {
    static func run(_ defaults: UserDefaults) async {
        let animal = IslandAnimal.named(defaults.string(forKey: IslandAnimal.key) ?? IslandAnimal.own.id)
        let long = defaults.double(forKey: "cardSearchFor"), rate = 24.0, from = 8.0
        let stage = CardStage(animal: animal, columns: CardStage.frame, sky: .Moment.dusk.sky)
        var small: [[Int32]] = []
        _ = await stage.play(at: (0..<Int((long > 0 ? long : 50) * rate)).map { from + Double($0) / rate }) { _, layers in
            // The animal alone: the land has its own way of coming back.
            let p = layers.animal
            small.append(stride(from: 0, to: p.count, by: 4).map { Int32(p[$0]) + Int32(p[$0 + 1]) + Int32(p[$0 + 2]) })
        }
        var found: [(from: Double, length: Double, differs: Int)] = []
        for i in 10..<small.count {
            for length in Int(4 * rate)...Int(6 * rate) where i + length < small.count {
                var sum = 0
                // The moment itself and a little before it, so it's moving the same way too.
                for back in [0, 3, 6] {
                    let a = small[i - back], b = small[i + length - back]
                    for p in stride(from: 0, to: a.count, by: 3) { sum += Int(abs(a[p] - b[p])) }
                }
                found.append((from + Double(i) / rate, Double(length) / rate, sum))
            }
            if i % 20 == 0 { await Task.yield() }
        }
        found.sort { $0.differs < $1.differs }
        guard !found.isEmpty else { return }
        let usual = max(found[found.count / 2].differs, 1)
        for f in found.prefix(12) { print("CARDSEARCH \(animal.id) from \(f.from) length \(f.length) differs \(f.differs * 100 / usual)% of usual") }
        print("CARDSEARCH done \(animal.id)")
    }
}
#endif
