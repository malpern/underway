import SwiftUI
import UnderwayCore

struct IslandView: View {
    let board: Board
    let layout: IslandLayout
    @State private var grabbed: CGFloat?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .top) {
            // With Reduce Motion nothing grows or slides: one look fades into the other.
            if reduceMotion { island.id(board.isOpen).transition(.opacity) } else { island }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(motion, value: board.isOpen)
        .animation(reduceMotion ? nil : motion, value: layout.openHeight)
        .animation(motion, value: board.work)
        .animation(motion, value: board.isPartial)
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder private var island: some View {
        let open = board.isOpen
        let size = open ? CGSize(width: IslandLayout.openWidth, height: layout.openHeight) : layout.rest
        let shape = UnevenRoundedRectangle(bottomLeadingRadius: open ? 28 : 14, bottomTrailingRadius: open ? 28 : 14, style: .continuous)
        ZStack(alignment: .top) {
            shape.fill(.black)
                .shadow(color: .black.opacity(open ? 0.32 : 0), radius: 16, y: 8)
                // Keeps its shape on a black menu bar or a dark window. A notch is already black.
                .overlay { if layout.notch == nil || open { shape.strokeBorder(.white.opacity(0.14), lineWidth: 1).padding(.top, -1) } }
            ZStack(alignment: .top) {
                if open {
                    Expanded(board: board, topInset: layout.topInset)
                        .fixedSize(horizontal: false, vertical: true)
                        .onGeometryChange(for: CGFloat.self, of: \.size.height) { layout.openHeight = $0 }
                        .accessibilityAction(.escape) { board.dismiss() }
                        .transition(arrival)
                } else if let undo = board.undo {
                    Button("Undo Dismiss") { board.restore(undo) }
                        .buttonStyle(.plain).font(.system(size: 12, weight: .medium))
                        .frame(height: layout.rest.height)
                } else if let lead = board.lead {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Rest(lead: lead, now: context.date, height: layout.rest.height)
                    }
                        .accessibilityAction { board.openByHand() }
                        .transition(arrival)
                } else if board.isPartial {
                    // An empty place would look like nobody is working.
                    Text("Can\u{2019}t see tasks").font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.6))
                        .frame(height: layout.rest.height)
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { board.openByHand() }
                        .transition(arrival)
                }
            }
            .frame(width: size.width, height: size.height, alignment: .top)
            .clipShape(shape)
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        .contentShape(shape)
        .onTapGesture { if !board.isOpen { board.openByHand() } }
        .gesture(DragGesture(minimumDistance: 5).onChanged { drag($0.translation.width) }.onEnded { _ in grabbed = nil; board.hold(false) })
        .contextMenu {
            if !board.isOpen { Button("Open (⌃⌥U)") { board.toggleByKey() } }
            AppMenu(board: board)
        }
        .offset(y: board.isEmpty && !reduceMotion ? -size.height : 0)
        .opacity(board.isEmpty ? 0 : 1)
    }

    /// Slides along the menu bar, and clicks into the middle.
    private func drag(_ moved: CGFloat) {
        guard layout.notch == nil else { return }
        board.hold(true)
        let pointer = NSEvent.mouseLocation.x
        let start = grabbed ?? pointer - moved - min(max(layout.offset, -layout.reach), layout.reach)
        grabbed = start
        let wanted = min(max(pointer - start, -layout.reach), layout.reach)
        let offset = abs(wanted) < 14 ? 0 : wanted
        if offset == 0, layout.offset != 0 { Haptic.play(.alignment) }
        if layout.offset != offset { layout.offset = offset }
    }

    private var motion: Animation { reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.38, dampingFraction: 1) }
    private var arrival: AnyTransition {
        reduceMotion ? .opacity : .asymmetric(
            insertion: .opacity.combined(with: .scale(scale: 0.94, anchor: .top)).animation(.spring(response: 0.38, dampingFraction: 1).delay(0.06)),
            removal: .opacity.animation(.easeOut(duration: 0.12)))
    }
}

private struct AppMenu: View {
    let board: Board
    var body: some View {
        if let undo = board.undo {
            Button("Undo Dismiss") { board.restore(undo) }
        }
        if !board.recent.isEmpty {
            Menu("Recently Dismissed") {
                ForEach(board.recent) { change in
                    Button("Restore “\(change.title)”") { board.restore(change) }
                }
            }
            Divider()
        }
        let successes = board.work.filter(\.isSuccess)
        if !successes.isEmpty {
            Button("Clear completed") { board.clearCompleted(successes) }
            Divider()
        }
        // Read each time the menu opens: it can also be turned off in System Settings.
        Toggle("Open at Login", isOn: Binding(get: { Login.isOn }, set: { Login.set($0) }))
        Menu("Task Timings") {
            Text("Median · Last 7 days")
            if let timings = board.timings {
                ForEach(timings.rows, id: \.label) { row in
                    Text(row.label + "    " + row.value)
                }
            } else { Text("Timings unavailable") }
        }
        Button("About Underway") { About.show() }
        Button("Quit Underway") { NSApp.terminate(nil) }
    }
}

private struct Rest: View {
    let lead: Work
    let now: Date
    let height: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack {
            Mark(work: lead, size: min(18, height - 10))
            Spacer()
            Text(label).font(.system(size: 12, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                .foregroundStyle(lead.state == .needsYou || lead.state == .stuck ? Tint.amber : .white)
                .contentTransition(reduceMotion ? .opacity : .numericText())
        }
        .padding(.leading, 9).padding(.trailing, 12)
        .frame(height: height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(lead.title), \(lead.showsEstimate(at: now) ? lead.timeLabel(at: now, spoken: true) : label)")
        .accessibilityAddTraits(.isButton)
    }

    private var label: String {
        switch lead.state {
        case .needsYou where lead.request == .answer: "Answer"
        case .needsYou: lead.request == .approval ? "Approval" : "Needs you"
        case .stuck: "Stuck"
        case .done: "Done"
        case .working where lead.isCompacting == true: "Compacting…"
        case .working where lead.isPaused: "Paused"
        case .working where !lead.isRunning: "Your turn"
        case .working where lead.isSilent(at: now): "Quiet"
        case .working: lead.timeLabel(at: now, compact: true)
        }
    }
}

private struct Expanded: View {
    let board: Board
    let topInset: CGFloat

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let completed = board.shown.filter { $0.grouped(at: context.date) }.sorted { $0.updated > $1.updated }
            let paused = board.shown.filter { $0.groupedPause(at: context.date) }
            let shown = board.shown.filter { !$0.grouped(at: context.date) && !$0.groupedPause(at: context.date) }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(shown.prefix(Board.most)) { work in
                    Row(work: work, board: board, now: context.date, hasOffer: work.session.flatMap { board.lowCapacity[$0] }?.current(at: context.date) == true, showsSteps: shown.count == 1, isAsking: board.asking == work.id, keyed: board.keyed, app: board.door(work)?.app, open: { board.open(work) }, pick: { board.pick(work) }) { board.answer(work, $0) }
                        .contextMenu {
                            if let session = work.session, board.localProjects[session] != nil {
                                Button("Handoff…") { board.prepareCheckpoint(session) }
                            }
                            if work.state != .needsYou {
                                Button(work.block == nil ? "Dismiss" : "Dismiss alert") { board.hideThread(work) }
                                Divider()
                            }
                            AppMenu(board: board)
                        }
                        // One piece while it moves, even when its mark or line changes on the way.
                        .geometryGroup()
                        .transition(.opacity)
                }
                if let latest = paused.first {
                    HStack {
                        Menu {
                            ForEach(paused) { item in
                                Menu(item.title + " — " + item.pauseDetail(at: context.date)) {
                                    if let session = item.session, board.localProjects[session] != nil {
                                        Button("Handoff…") { board.prepareCheckpoint(session) }
                                    }
                                    if !item.gallery.isEmpty {
                                        Button("See Result") { ResultWindow.show(item, board: board) }
                                    }
                                    Button("Open conversation") { board.open(item) }.disabled(board.door(item) == nil)
                                    Button("Dismiss") { board.hideThread(item) }
                                }
                            }
                            Divider()
                            Button(paused.count == 1 ? "Dismiss" : "Dismiss all \(paused.count)") { board.clearPaused(paused) }
                        } label: {
                            HStack {
                                Image(systemName: "pause.circle").foregroundStyle(.secondary)
                                Text("Paused · \(paused.count)").fontWeight(.semibold)
                            }
                        }
                        .menuStyle(.borderlessButton)
                        Spacer()
                        if paused.contains(where: { row in
                            row.session.flatMap { board.lowCapacity[$0] }?.current(at: context.date) == true
                        }) {
                            Text("Handoff available").foregroundStyle(Tint.amber).font(.callout)
                        }
                    }
                    .padding(.top, 9)
                    Text(Work.pauseSummary(paused, at: context.date) ?? latest.pauseDetail(at: context.date))
                        .font(.callout).foregroundStyle(.secondary).lineLimit(2)
                        .padding(.bottom, 9)
                }
                if let latest = completed.first {
                    Menu {
                        ForEach(completed) { item in
                            if item.gallery.isEmpty {
                                Button(item.title + " — " + item.subtitle(at: context.date)) { board.open(item) }
                                    .disabled(board.door(item) == nil)
                            } else {
                                Menu(item.title) {
                                    Button("See Result") { ResultWindow.show(item, board: board) }
                                    Button("Open conversation") { board.open(item) }.disabled(board.door(item) == nil)
                                }
                            }
                        }
                        Divider()
                        Button("Dismiss all \(completed.count)") { board.clearCompleted(completed) }
                    } label: {
                        HStack {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                            Text("Completed · \(completed.count)").fontWeight(.semibold)
                            Text(latest.title).foregroundStyle(.secondary).lineLimit(1)
                            Spacer()
                        }
                    }
                    .menuStyle(.borderlessButton)
                    .padding(.vertical, 9)
                    .contextMenu { AppMenu(board: board) }
                }
                if let undo = board.undo {
                    HStack {
                        Text(undo.count == 1 ? "Dismissed “\(undo[0].title)”" : "Dismissed \(undo.count) tasks").lineLimit(1)
                        Spacer()
                        Button("Undo") { board.restore(undo) }
                    }.font(.system(size: 13)).padding(.vertical, 8)
                } else if shown.isEmpty && paused.isEmpty && completed.isEmpty && !board.recent.isEmpty {
                    Menu("Recently Dismissed") {
                        ForEach(board.recent) { change in
                            Button("Restore “\(change.title)”") { board.restore(change) }
                        }
                    }.padding(.vertical, 8)
                }
                if shown.count > Board.most {
                    Text("and \(shown.count - Board.most) more").font(.system(size: 12)).foregroundStyle(.white.opacity(0.6)).padding(.vertical, 6)
                }
                if board.isPartial {
                    Text("Little Herd isn\u{2019}t answering, so some tasks may be missing.").font(.system(size: 12)).foregroundStyle(.white.opacity(0.6)).padding(.vertical, 6)
                }
            }
        }
        .padding(.top, topInset + 8).padding(.horizontal, 20).padding(.bottom, 12)
    }
}

private struct Row: View {
    let work: Work
    let board: Board
    let now: Date
    let hasOffer: Bool
    let showsSteps: Bool
    /// Its question is the one laid out in full.
    let isAsking: Bool
    let keyed: String?
    /// Where a click leads, if anywhere.
    let app: String?
    let open: () -> Void
    let pick: () -> Void
    let answer: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if isAsking, let question = work.question {
                Ask(title: work.title, question: question, showsKeys: keyed == question.id, answer: answer)
            } else if work.state == .needsYou, work.question != nil {
                Button(action: pick) { line }.buttonStyle(.plain).accessibilityHint("Shows the choices")
            } else {
                if let app { Button(action: open) { line }.buttonStyle(Opens()).help("Open in \(app)").accessibilityHint("Opens \(app)") } else { line }
                if showsSteps, work.isRunning, !work.steps.isEmpty { Steps(work: work).padding(.top, 13) }
            }
            if let simulator = work.simulator {
                Label { Text(verbatim: simulator) } icon: { Image(systemName: "display") }
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .padding(.leading, 42).padding(.top, 4)
            }
            if !work.gallery.isEmpty {
                Button { ResultWindow.show(work, board: board) } label: {
                    Label("See Result", systemImage: "photo.on.rectangle")
                        .font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(.white.opacity(0.12), in: Capsule())
                }.buttonStyle(.plain).padding(.leading, 42).padding(.top, 6)
                    .help("See Result").accessibilityValue("\(work.gallery.count) screenshots")
            }
        }
        .foregroundStyle(.white)
        .padding(.vertical, 8)

    }

    private var line: some View {
        HStack(spacing: 12) {
            if work.request == nil { Mark(work: work, size: 30) }
            VStack(alignment: .leading, spacing: 2) {
                Text(work.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                Text(work.approvalDetail ?? work.subtitle(at: now))
                    .font(.system(size: 12.5))
                    .foregroundStyle(.white.opacity(work.state == .working ? 0.62 : 0.92))
                    .lineLimit(work.state == .working ? 1 : 3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if let request = work.request {
                RequestBadge(request: request).fixedSize()
            } else if hasOffer {
                Text("Handoff available").font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Tint.amber).fixedSize()
                    .help("Review Handoff in Underway on your iPhone.")
            } else {
                Text(work.timeLabel(at: now, compact: true)).font(.system(size: 12, weight: .medium)).monospacedDigit()
                    .foregroundStyle(.white.opacity(0.62)).fixedSize()
            }
        }
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(work.title), \(spoken). \(work.subtitle(at: now)), \(hasOffer ? "Handoff available" : work.timeLabel(at: now, spoken: true))")
        .accessibilityAddTraits(work.state == .needsYou || app != nil ? [] : .isStaticText)
    }

    private var spoken: String {
        switch work.state { case .needsYou: work.request?.rawValue ?? "needs you"; case .stuck: "stuck"; case .done: "done"; case .working: work.isRunning ? "working" : "waiting" }
    }
}

/// Enough to decide on: the question, why it matters, a picture if there is one,
/// and what each choice leads to.
private struct Ask: View {
    let title: String
    let question: Work.Question
    let showsKeys: Bool
    let answer: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.72)).lineLimit(1)
                    Spacer(minLength: 4)
                    RequestBadge(request: .answer).fixedSize()
                }
                Text(question.text).font(.system(size: 15, weight: .semibold)).lineLimit(3)
                if let why = question.why {
                    Text(why).font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.78)).lineLimit(4)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            if let picture = question.picture { Picture(url: picture) }
            VStack(spacing: 6) {
                ForEach(Array(question.options.enumerated()), id: \.element.label) { index, option in
                    let isPick = option.label == question.recommended
                    Button { answer(option.label) } label: {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 1) {
                                HStack(spacing: 6) {
                                    Text(option.label).font(.system(size: 13, weight: .semibold))
                                    if isPick { Text("Recommended").font(.system(size: 11, weight: .medium)).opacity(0.68) }
                                }
                                Text(option.result.prefix(1).uppercased() + option.result.dropFirst()).font(.system(size: 12)).opacity(isPick ? 0.8 : 0.72).lineLimit(2)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                            if showsKeys { Text("\(index + 1)").font(.system(size: 13, weight: .semibold)).monospacedDigit().opacity(0.6) }
                        }
                    }
                    .buttonStyle(Choice(isPick: isPick))
                }
            }
            .modifier(Settled(id: question.id))
        }
    }
}

/// Click to see it full size.
private struct Picture: View {
    let url: URL
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Button { NSWorkspace.shared.open(url) } label: {
                    Image(nsImage: image).resizable().scaledToFit()
                        .frame(maxWidth: .infinity, maxHeight: 170)
                        .clipShape(.rect(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain).help("Open full size").accessibilityLabel("Picture. Opens full size.")
            } else {
                Color.clear.frame(height: 0)
            }
        }
        .task(id: url) { image = NSImage(contentsOf: url) }
    }
}

/// The island opens under a pointer that may be about to click something else,
/// so answers wait a moment before they can be pressed.
private struct Settled: ViewModifier {
    let id: String
    @State private var ready = false
    func body(content: Content) -> some View {
        content.allowsHitTesting(ready).task(id: id) {
            ready = false
            try? await Task.sleep(for: .milliseconds(600))
            ready = true
        }
    }
}

/// A row that leads to its conversation. It lights up under the pointer, and otherwise looks like any other.
private struct Opens: ButtonStyle {
    @State private var isPointedAt = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background { RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white.opacity(configuration.isPressed ? 0.2 : isPointedAt ? 0.11 : 0)).padding(.horizontal, -10).padding(.vertical, -6) }
            .onHover { isPointedAt = $0 }
            .animation(.easeOut(duration: 0.12), value: isPointedAt)
    }
}

private struct Choice: ButtonStyle {
    let isPick: Bool
    @State private var isPointedAt = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isPick ? .black : .white)
            .padding(.horizontal, 13).padding(.vertical, 8).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(isPick ? AnyShapeStyle(Tint.amber) : AnyShapeStyle(.white.opacity(isPointedAt ? 0.22 : 0.14)), in: .rect(cornerRadius: 14, style: .continuous))
            .brightness(isPick && isPointedAt ? 0.05 : 0)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
            .contentShape(.rect)
            .onHover { isPointedAt = $0 }
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
            .animation(.easeOut(duration: 0.12), value: isPointedAt)
    }
}

private struct Steps: View {
    let work: Work
    var body: some View {
        HStack(alignment: .top, spacing: 5) {
            ForEach(Array(work.steps.enumerated()), id: \.offset) { index, name in
                VStack(alignment: .leading, spacing: 6) {
                    Capsule().fill(.white.opacity(index < work.step ? 1 : 0.2)).frame(height: 5)
                        .overlay { if index == work.step { Glow(shape: Capsule()) } }
                    Text(name).font(.system(size: 11, weight: index == work.step ? .semibold : .regular))
                        .foregroundStyle(.white.opacity(index == work.step ? 1 : 0.55)).lineLimit(1).minimumScaleFactor(0.8)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(min(work.step + 1, work.steps.count)) of \(work.steps.count)")
    }
}

/// The step under way breathes. It never fills, because nobody knows how far along it is.
/// The system draws the breathing, so the app itself does nothing while it goes on.
private struct Glow<S: Shape>: NSViewRepresentable {
    let shape: S
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> Breath { Breath() }
    func updateNSView(_ view: Breath, context: Context) {
        view.outline = { shape.path(in: $0).cgPath }
        view.isStill = reduceMotion
    }

    final class Breath: NSView {
        var outline: (CGRect) -> CGPath = { CGPath(rect: $0, transform: nil) } { didSet { needsLayout = true } }
        var isStill = false { didSet { if isStill != oldValue { breathe() } } }
        private let drawing = CAShapeLayer()

        init() {
            super.init(frame: .zero)
            wantsLayer = true
            drawing.fillColor = .white
            drawing.actions = ["path": NSNull(), "position": NSNull(), "bounds": NSNull(), "opacity": NSNull()]
            layer?.addSublayer(drawing)
        }
        required init?(coder: NSCoder) { fatalError("not used") }

        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func layout() {
            super.layout()
            drawing.frame = bounds
            drawing.path = outline(bounds)
        }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); breathe() }

        private func breathe() {
            drawing.removeAllAnimations()
            drawing.opacity = isStill ? 0.6 : 0.42
            guard !isStill, window != nil else { return }
            let breath = CABasicAnimation(keyPath: "opacity")
            breath.fromValue = 0.42
            breath.toValue = 0.78
            breath.duration = 1.1
            breath.autoreverses = true
            breath.repeatCount = .infinity
            breath.isRemovedOnCompletion = false
            breath.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            // Slow enough that fifteen steps a second look the same as sixty.
            breath.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 20, preferred: 15)
            drawing.add(breath, forKey: "breath")
        }
    }
}

struct Mark: View {
    let work: Work
    let size: CGFloat

    var body: some View {
        Group {
            switch work.state {
            case .needsYou where work.approvalDetail != nil: badge("shield.fill", Tint.amber)
            case .needsYou: badge("questionmark", Tint.amber)
            case .stuck: badge("exclamationmark", Tint.amber)
            case .done: badge("checkmark", Tint.green)
            case .working where work.isPaused: badge("pause.fill", .white.opacity(0.24), .white.opacity(0.9))
            case .working where !work.isRunning: badge("bubble.left.fill", .white.opacity(0.24), .white.opacity(0.9))
            case .working: Ring(count: max(1, work.steps.count), current: work.steps.isEmpty ? 0 : work.step, isOpenEnded: work.steps.isEmpty)
            }
        }
        .frame(width: size, height: size)
    }

    private func badge(_ symbol: String, _ color: Color, _ ink: Color = .black) -> some View {
        Circle().fill(color).overlay {
            Image(systemName: symbol).font(.system(size: size * (ink == .black ? 0.5 : 0.44), weight: .bold)).foregroundStyle(ink)
        }
    }
}

struct Ring: View {
    let count: Int
    let current: Int
    var isOpenEnded = false

    var body: some View {
        GeometryReader { space in
            let width = space.size.width * 0.13
            // Past twelve steps the gaps would swallow the segments.
            let parts = min(count, 12)
            let position = count > 12 ? current * parts / count : current
            ZStack {
                ForEach(0..<parts, id: \.self) { index in
                    let arc = Arc(index: index, count: parts, isOpenEnded: isOpenEnded).stroke(style: .init(lineWidth: width, lineCap: .round))
                    arc.foregroundStyle(.white.opacity(index < position ? 1 : 0.2))
                    if index == position { Glow(shape: arc) }
                }
            }
            .padding(width / 2)
        }
    }
}
