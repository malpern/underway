import SwiftUI

struct WorkList: View {
    let desk: Desk
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 30) {
                    if desk.reach == .unreachable, !desk.work.isEmpty {
                        Label("Can’t reach your Mac. This may be out of date.", systemImage: "wifi.slash").font(.subheadline).foregroundStyle(.secondary)
                    }
                    ForEach(desk.work) { work in
                        Group {
                            if work.state == .needsYou, let question = work.question { Ask(desk: desk, work: work, question: question) } else { Row(work: work) }
                        }
                        .transition(.opacity)
                    }
                }
                .padding(.horizontal, 20).padding(.vertical, 12)
                .frame(maxWidth: 600).frame(maxWidth: .infinity)
            }
            .overlay { if desk.work.isEmpty { Nothing(desk: desk) } }
            .background(.black)
            .navigationTitle("Underway")
            .toolbar {
                if desk.reach == .fine {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            Toggle("Show the card today", systemImage: "platter.filled.top.iphone", isOn: Binding { !desk.isHidden } set: { desk.showCard($0) })
                        } label: { Label("Options", systemImage: "ellipsis") }
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if desk.isHidden, desk.reach == .fine {
                    Button("Show the card again") { desk.showCard(true) }.buttonStyle(.glass).controlSize(.large).padding(.bottom, 8)
                }
            }
        }
        .animation(reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.38, dampingFraction: 1), value: desk.work)
        // The only two touches: an answer landed, or it didn't.
        .sensoryFeedback(.success, trigger: desk.landed)
        .sensoryFeedback(.error, trigger: desk.failed)
        .task(id: phase == .active) { if phase == .active { await desk.follow() } }
    }
}

private struct Nothing: View {
    let desk: Desk
    var body: some View {
        switch desk.reach {
        case .looking: ProgressView()
        case .fine: ContentUnavailableView("Nothing under way", systemImage: "circle.dashed", description: Text("Work appears here when an agent starts it."))
        case .notConnected: ContentUnavailableView("Connect your Mac", systemImage: "qrcode.viewfinder",
            description: Text("On your Mac, right-click Underway at the top of the screen and choose Connect iPhone. Then point this iPhone’s camera at the code."))
        case .refused: ContentUnavailableView("Connect again", systemImage: "qrcode.viewfinder",
            description: Text("Your Mac no longer knows this iPhone. Choose Connect iPhone there and scan the new code."))
        case .unreachable: ContentUnavailableView("Can’t reach your Mac", systemImage: "wifi.slash",
            description: Text("Check that your Mac is awake and Tailscale is on, here and there."))
        }
    }
}

private struct Row: View {
    let work: Work
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            VStack(alignment: .leading, spacing: 13) {
                HStack(spacing: 12) {
                    Mark(state: work.state, steps: work.steps.count, step: work.step, size: 36)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(work.title).font(.headline)
                        Text(work.subtitle(at: context.date)).font(.subheadline).foregroundStyle(.white.opacity(work.state == .working ? 0.65 : 0.92))
                    }
                    Spacer(minLength: 0)
                    Text(work.elapsed(at: context.date)).font(.subheadline).monospacedDigit().foregroundStyle(.white.opacity(0.65)).fixedSize()
                }
                .accessibilityElement(children: .combine)
                if work.state == .working, !work.steps.isEmpty { StepBar(steps: work.steps, step: work.step) }
            }
        }
    }
}

/// Everything needed to decide, as on the Mac.
private struct Ask: View {
    let desk: Desk
    let work: Work
    let question: Work.Question

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Mark(state: .needsYou, steps: 0, step: 0, size: 20)
                    Text(work.title).font(.subheadline).foregroundStyle(.white.opacity(0.65))
                }
                Text(question.text).font(.title2.bold()).tracking(-0.3).fixedSize(horizontal: false, vertical: true)
                if let why = question.why { Text(why).foregroundStyle(.white.opacity(0.82)).fixedSize(horizontal: false, vertical: true) }
            }
            .accessibilityElement(children: .combine)
            if let picture = desk.pictures[question.id] {
                Image(uiImage: picture).resizable().scaledToFit().frame(maxHeight: 420).clipShape(.rect(cornerRadius: 14, style: .continuous)).accessibilityLabel("Picture")
            }
            VStack(spacing: 9) {
                ForEach(question.options, id: \.label) { option in
                    let isPick = option.label == question.recommended
                    Button { desk.answer(work, option.label) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text(option.label).font(.headline)
                                if isPick { Text("Recommended").font(.footnote.weight(.medium)).opacity(0.7) }
                            }
                            Text(option.result.prefix(1).uppercased() + option.result.dropFirst()).font(.subheadline).opacity(0.8)
                        }
                        .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(Choice(isPick: isPick, isSending: desk.sending == option.label))
                    .disabled(desk.sending != nil)
                }
            }
        }
        .task(id: question.id) { await desk.loadPicture(work) }
    }
}

private struct Choice: ButtonStyle {
    let isPick: Bool
    let isSending: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isPick ? .black : .white)
            .padding(.horizontal, 16).padding(.vertical, 12)
            .background(isPick ? AnyShapeStyle(Tint.amber) : AnyShapeStyle(.white.opacity(0.15)), in: .rect(cornerRadius: 18, style: .continuous))
            .overlay(alignment: .trailing) { if isSending { ProgressView().tint(isPick ? .black : .white).padding(.trailing, 16) } }
            .opacity(configuration.isPressed ? 0.8 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
            .contentShape(.rect)
    }
}
