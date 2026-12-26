import ActivityKit
import AppIntents

/// An answer from the card. Locked, the phone asks for Face ID first.
struct AnswerIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Answer a question"
    static let isDiscoverable = false
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Work") var work: String
    @Parameter(title: "Question") var question: String
    @Parameter(title: "Answer") var option: String

    init() {}
    init(work: String, question: String, option: String) { (self.work, self.question, self.option) = (work, question, option) }

    func perform() async throws -> some IntentResult {
        guard let mac = Mac.paired else { return .result() }
        var line: String
        do { line = try await mac.say(.answer(work: work, question: question, option: option)).accepted ? "You chose: \(option)" : "Already settled" }
        catch { line = "Couldn’t reach your Mac. Open Underway to try again." }
        // The Mac sends the real change in a moment. This is so the press is seen to land.
        for activity in Activity<CardAttributes>.activities {
            guard var card = activity.content.state.card, card.question == question else { continue }
            card.line = line
            if line.hasPrefix("Couldn") { card.options = [] } else { (card.state, card.question, card.options) = (.working, nil, []) }
            guard let box = try? mac.seal.close(card, .card) else { continue }
            await activity.update(.init(state: .init(box: box), staleDate: nil))
        }
        return .result()
    }
}
