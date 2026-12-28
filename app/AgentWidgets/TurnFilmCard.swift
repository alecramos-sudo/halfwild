import ActivityKit
import SwiftUI
import WidgetKit

/// The Lock Screen's card once the app has drawn its film (CardFilm): the whole card is the person's
/// animal at home, and the words are in its sky. It's the same height while the agent works and once
/// it has answered, and the animal lands when the answer does.
struct TurnFilmCard: View {
    let show: CardFilm.Show
    let reel: URL
    let context: ActivityViewContext<AgentTurnAttributes>

    var body: some View {
        GeometryReader { card in
            // Drawn for this phone's width; on anything wider it's drawn up to fill it.
            let art = max(CardFilm.art, card.size.width / CGFloat(show.columns))
            CardFilmView(reel: reel, started: context.attributes.startedAt, finished: context.state.finishedAt,
                         size: CGSize(width: CGFloat(show.columns) * art, height: CGFloat(CardFilm.rows) * art))
                .frame(width: card.size.width, height: card.size.height, alignment: .bottomLeading)
                .clipped()
        }
        .frame(height: CGFloat(CardFilm.rows) * CardFilm.art)
        .overlay {
            // The sky deeper behind the words, so they read at any hour. The wren's wood at noon is the
            // hardest: with less, an answer's third line was lost on its pale trunks.
            LinearGradient(stops: [.init(color: .black.opacity(0.55), location: 0), .init(color: .black.opacity(0.5), location: 0.4),
                                   .init(color: .clear, location: 0.7)], startPoint: .top, endPoint: .bottom)
        }
        .overlay(alignment: .top) {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                words.frame(maxWidth: .infinity, alignment: .leading)
                TurnClock(context: context)
                    .font(.system(size: 13, weight: .medium).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.8))
                    .frame(maxWidth: 44, alignment: .trailing)
            }
            .padding(.horizontal, 18)
            .padding(.top, 14)
        }
        // A new status is a new card to iOS, which melts the old one into it: the film stood still
        // for most of a second with its top picture over everything. The words just change.
        .transition(.identity)
        .contentTransition(.identity)
        .transaction { $0.animation = nil; $0.disablesAnimations = true }
    }

    /// The answer, or what it's doing and what was asked.
    @ViewBuilder private var words: some View {
        if let reply = context.state.reply {
            // Paragraphs run on: an empty line would take one of its three.
            Text(reply.split(whereSeparator: \.isNewline).joined(separator: " "))
                .font(.system(size: 15))
                .foregroundStyle(.white)
                .lineLimit(3)
        } else {
            VStack(alignment: .leading, spacing: 3) {
                Text(TurnActivityWidget.doing(context))
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.white)
                Text(context.attributes.question)
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.8))
            }
            .lineLimit(1)
        }
    }
}
