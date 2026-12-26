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
        guard let seal = CardKey.seal else { return .result() }
        var isSent = false
        if let body = try? JSONEncoder().encode(Answer(work: work, question: question, option: option)) {
            isSent = (try? await Cloud().leave(Letter(Letter.answer(question), body))) != nil
        }
        // The Mac sends the real change in a moment. This is so the press is seen to land.
        for activity in Activity<CardAttributes>.activities {
            guard var card = activity.content.state.card, card.question == question else { continue }
            card.options = []
            if isSent { (card.state, card.question, card.line) = (.working, nil, "You chose: \(option)") }
            else { card.line = "Couldn’t send that. Open Underway to try again." }
            guard let box = try? seal.close(card) else { continue }
            await activity.update(.init(state: .init(box: box), staleDate: nil))
        }
        return .result()
    }
}
