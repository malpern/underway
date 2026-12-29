import SwiftUI

struct WorkList: View {
    let model: Model
    @State private var isCheckingStatus = false
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 30) {
                    if model.reach == .offline, !model.work.isEmpty {
                        Label("Offline. This may be out of date.", systemImage: "wifi.slash").font(.subheadline).foregroundStyle(.secondary)
                    }
                    if model.isPartial, !model.work.isEmpty {
                        Text("Little Herd isn’t answering on your Mac, so some tasks may be missing.").font(.subheadline).foregroundStyle(.secondary)
                    }
                    ForEach(model.work) { work in
                        Group {
                            if work.state == .needsYou, let question = work.question { Ask(model: model, work: work, question: question) }
                            else {
                                HStack(spacing: 4) {
                                    Button { model.open(work) } label: { Row(work: work) }
                                        .buttonStyle(Opens())
                                        .accessibilityHint(work.link == nil ? "Explains why this conversation can’t open" : "Opens the conversation")
                                    if let block = work.block {
                                        Button { model.dismiss(block) } label: {
                                            Image(systemName: "xmark.circle.fill")
                                                .symbolRenderingMode(.hierarchical).font(.title2)
                                                .frame(width: 44, height: 44)
                                        }
                                        .buttonStyle(Opens())
                                        .foregroundStyle(.secondary)
                                        .accessibilityLabel("Dismiss alert for \(work.title)")
                                    }
                                }
                            }
                        }
                        // One piece while it moves, even when its mark or line changes on the way.
                        .geometryGroup()
                        .transition(.opacity)
                    }
                }
                .padding(.horizontal, 20).padding(.vertical, 12)
                .frame(maxWidth: 600).frame(maxWidth: .infinity)
            }
            .overlay { if model.work.isEmpty { Nothing(model: model) } }
            .background(.black)
            .navigationTitle("Underway")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        if model.reach == .fine {
                            Toggle("Show the card today", systemImage: "platter.filled.top.iphone", isOn: Binding { !model.isHidden } set: { model.showCard($0) })
                        }
                        Button("Status", systemImage: "checkmark.circle") { isCheckingStatus = true }
                    } label: { Label("Options", systemImage: "ellipsis") }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if model.isHidden, model.reach == .fine {
                    Button("Show the card again") { model.showCard(true) }.buttonStyle(.glass).controlSize(.large).padding(.bottom, 8)
                }
            }
        }
        .animation(reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.38, dampingFraction: 1), value: model.work)
        .alert(model.note?.title ?? "", isPresented: Binding { model.note != nil } set: { if !$0 { model.note = nil } }) {} message: { Text(model.note?.text ?? "") }
        .sheet(isPresented: $isCheckingStatus) { Status(model: model) }
        // The only two touches: an answer landed, or it didn't.
        .sensoryFeedback(.success, trigger: model.landed)
        .sensoryFeedback(.error, trigger: model.failed)
        .task(id: phase == .active) { if phase == .active { await model.follow() } }
    }
}

private struct Nothing: View {
    let model: Model
    var body: some View {
        switch model.reach {
        case .looking: ProgressView()
        case .fine: ContentUnavailableView("Nothing under way", systemImage: "circle.dashed", description: Text(model.isPartial ? "Little Herd isn’t answering on your Mac, so some tasks may be missing." : "Work appears here when an agent starts it."))
        case .noMac: ContentUnavailableView("Waiting for your Mac", systemImage: "macbook.and.iphone",
            description: Text("Open Underway on a Mac that uses the same Apple Account. The two find each other through iCloud."))
        case .noAccount: ContentUnavailableView("Sign in to iCloud", systemImage: "icloud.slash",
            description: Text("Underway reaches your Mac through iCloud. Sign in on this iPhone with the same Apple Account."))
        case .offline: ContentUnavailableView("Can’t reach iCloud", systemImage: "wifi.slash", description: Text("Check your connection. Underway keeps trying."))
        }
    }
}

private struct Opens: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.contentShape(.rect).opacity(configuration.isPressed ? 0.55 : 1).animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

private struct Row: View {
    let work: Work
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            VStack(alignment: .leading, spacing: 13) {
                HStack(spacing: 12) {
                    Mark(state: work.state, steps: work.steps.count, step: work.step, size: 36, isYourTurn: !work.isRunning)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(work.title).font(.headline)
                        Text(work.subtitle(at: context.date)).font(.subheadline).foregroundStyle(.white.opacity(work.state == .working ? 0.65 : 0.92))
                    }
                    Spacer(minLength: 0)
                    Text(work.elapsed(at: context.date)).font(.subheadline).monospacedDigit().foregroundStyle(.white.opacity(0.65)).fixedSize()
                }
                .accessibilityElement(children: .combine)
                if work.isRunning, !work.steps.isEmpty { StepBar(steps: work.steps, step: work.step) }
            }
        }
    }
}

/// Everything needed to decide, as on the Mac.
private struct Ask: View {
    let model: Model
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
            if let picture = model.pictures[question.id] {
                Image(uiImage: picture).resizable().scaledToFit().frame(maxHeight: 420).clipShape(.rect(cornerRadius: 14, style: .continuous)).accessibilityLabel("Picture")
            }
            VStack(spacing: 9) {
                ForEach(question.options, id: \.label) { option in
                    let isPick = option.label == question.recommended
                    Button { model.answer(work, option.label) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text(option.label).font(.headline)
                                if isPick { Text("Recommended").font(.footnote.weight(.medium)).opacity(0.7) }
                            }
                            Text(option.result.prefix(1).uppercased() + option.result.dropFirst()).font(.subheadline).opacity(0.8)
                        }
                        .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(Choice(isPick: isPick, isSending: model.sending?.option == option.label && model.sending?.question == question.id))
                    .disabled(model.sending != nil)
                }
                if model.isWaitingForMac, model.sending?.question == question.id {
                    Text("Sent. Your Mac takes it when it’s awake.").font(.subheadline).foregroundStyle(.white.opacity(0.65)).padding(.top, 4)
                }
            }
        }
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
