import Foundation
import Testing
@testable import Agent

/// Handing a thread to the other person on the Mac, and picking who answers.
@MainActor
@Suite(.serialized)
struct TwoPeopleTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "two-people-\(UUID().uuidString)")
    private let two = [AgentChoice(id: "a", label: "Claude", pays: "Replies use your Claude plan’s limits", current: true),
                       AgentChoice(id: "b", label: "Codex", pays: "Replies use your ChatGPT plan’s limits", current: false)]

    private let fence = ThreadSummary(id: "t_fence", kind: .work, title: "The fence", updatedAt: .now, preview: "", unread: 0)

    private func model(_ client: StandInClient, features: [String]) async -> AppModel {
        await client.set(features: features)
        let model = AppModel(client: client, offlineFolder: folder)
        await model.probe()
        return model
    }

    @Test func aThreadIsHandedOverInItsOwnWords() async throws {
        let client = StandInClient()
        await client.set(peer: "Sam")
        let model = await model(client, features: ["handoffs"])
        #expect(model.peer?.name == "Sam")
        model.handOff(fence)
        #expect(model.currentThreadID == "t_fence")
        for _ in 0..<200 where await client.sent.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        #expect(await client.sent.map(\.text) == ["Hand this over to Sam."])
    }

    @Test func withNobodyThereNothingIsSent() async throws {
        let client = StandInClient()
        let model = await model(client, features: ["todos"])
        model.handOff(fence)
        try await Task.sleep(for: .milliseconds(100))
        #expect(await client.sent.isEmpty && model.currentThreadID != "t_fence")
    }

    /// Kept on the phone like any other change, so it has to come back from there as it was.
    @Test func sharingATodoShowsAtOnceAndReachesTheServer() async throws {
        let milk = AgentReminder(id: "t-0123456789ab", title: "Buy milk")
        for change in [TodoChange.share("Shared with Sam", tap: "1"), .share(nil, tap: "2")] {
            let kept = try JSONEncoder().encode(change)
            #expect(try JSONDecoder().decode(TodoChange.self, from: kept) == change)
            // An app from before this reads it as a change it knows, that changes nothing.
            #expect(try #require(JSONSerialization.jsonObject(with: kept) as? [String: Any])["kind"] as? String == "patch")
        }
        let on = TodoChange.share("Shared with Sam", tap: "1").apply(milk.id, to: [milk])
        #expect(on.map(\.shared) == ["Shared with Sam"])
        #expect(TodoChange.share(nil, tap: "2").apply(milk.id, to: on).map(\.shared) == [nil])
        let client = StandInClient()
        await client.set(peer: "Sam")
        await client.set(features: ["todos.share"])
        await client.set(todos: [milk])
        #expect(try await TodoChange.share("Shared with Sam", tap: "1").send(milk.id, client: client)?.shared == "Shared with Sam")
        #expect(try await TodoChange.share(nil, tap: "2").send(milk.id, client: client)?.shared == nil)
        #expect(await client.log == ["share t-0123456789ab true", "share t-0123456789ab false"])
    }

    /// Dropped, the words written next would still cross once the server could share again.
    @Test func takingOneOffTheOtherListWaitsForAServerThatCan() async {
        let suite = "two-people-\(UUID().uuidString)"
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        await ReminderHandover.$suite.withValue(suite) {
            let client = StandInClient(), rename = TodoChange.patch(title: "Only mine", due: nil)
            await client.set(todos: [AgentReminder(id: "t-1", title: "Milk", shared: "Shared with Sam")])
            ReminderHandover.hold(.init(id: "t-1", change: .share("Shared with Sam", tap: "1")))
            ReminderHandover.hold(.init(id: "t-1", change: .share(nil, tap: "2")))
            ReminderHandover.hold(.init(id: "t-1", change: rename))
            await ReminderHandover.flush(client: client)
            #expect(ReminderHandover.pending.map(\.change) == [.share(nil, tap: "2"), rename])
        }
    }

    @Test func aSharedTodoIsReadFromTheServerAndKept() throws {
        let row = try JSONDecoder.brain.decode(AgentReminder.self, from: Data(#"{"id": "t-1", "title": "Milk", "shared": "Shared with Sam"}"#.utf8))
        #expect(row.shared == "Shared with Sam")
        #expect(try JSONDecoder.brain.decode(AgentReminder.self, from: JSONEncoder.brain.encode(row)).shared == "Shared with Sam")
    }

    @Test func anotherAgentAnswersOnceTheMacSaysSo() async {
        let client = StandInClient()
        await client.set(agents: two)
        let model = await model(client, features: ["agents"])
        await model.loadAgents()
        #expect(model.agents == two)
        await model.answer(with: two[1])
        #expect(model.agents.first(where: \.current)?.label == "Codex")
        #expect(model.switchTrouble == nil && model.switchingTo == nil)
    }

    @Test func oneThatCantAnswerLeavesTheOldOneAndSaysWhy() async {
        let client = StandInClient()
        await client.set(agents: two, refuses: "Codex on your Mac is signed out.")
        let model = await model(client, features: ["agents"])
        await model.loadAgents()
        await model.answer(with: two[1])
        #expect(model.agents == two)
        #expect(model.switchTrouble == "Codex on your Mac is signed out.")
        #expect(model.switchingTo == nil)
    }

    /// Settings may be open before health has said there's a list.
    @Test func theListComesOnceTheServerSaysItHasOne() async {
        let client = StandInClient()
        await client.set(agents: two)
        let model = await model(client, features: [])
        await model.loadAgents()
        #expect(model.agents.isEmpty)
        await client.set(features: ["agents"])
        await model.probe()
        await model.loadAgents()
        #expect(model.agents == two)
    }

    @Test func aServerWithoutTheListIsNeverAsked() async {
        let client = StandInClient()
        await client.set(agents: two)
        let model = await model(client, features: ["todos"])
        await model.loadAgents()
        #expect(model.agents.isEmpty)
    }
}
