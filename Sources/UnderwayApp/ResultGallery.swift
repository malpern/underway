import SwiftUI
#if os(macOS)
import UnderwayCore
#endif

struct ResultGallery: View {
    let work: Work
    let feedback: FeedbackBox?
    @State private var editing: UUID?
    let shots: [Work.Screenshot]
    #if os(iOS)
    let recover: (Work.Screenshot) async -> Void
    #endif
    let image: (Work.Screenshot) -> Image?
    @State private var selected: UUID?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let first = shots.first {
            let current = selected.flatMap { id in shots.first { $0.id == id } } ?? first
            let index = shots.firstIndex(of: current) ?? 0
            if let editing, let shot = shots.first(where: { $0.id == editing }),
               let feedback, let image = image(shot), let session = work.session,
               let target = Feedback.destination(session) {
                FeedbackEditor(item: image, target: target) { mark, note, audio in
                    let packet = Feedback(task: work.id, session: session, shot: shot.id, mark: mark, note: note, audio: audio)
                    guard feedback.accept(packet) else { return false }
                    self.editing = nil
                    return true
                } cancel: { self.editing = nil }
            } else {
            VStack(spacing: 12) {
                #if os(iOS)
                TabView(selection: Binding(get: { current.id }, set: { selected = $0 })) {
                    ForEach(shots) { shot in
                        page(shot).tag(shot.id)
                    }
                }.tabViewStyle(.page(indexDisplayMode: .never))
                #else
                page(current).id(current.id)
                #endif
                if let caption = current.caption {
                    Text(verbatim: caption).font(.body).multilineTextAlignment(.center)
                        .textSelection(.enabled).padding(.horizontal)
                }
                HStack(spacing: 16) {
                    Button { selected = shots[max(0, index - 1)].id } label: {
                        Image(systemName: "chevron.left").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Previous screenshot").disabled(index == 0)
                    #if os(macOS)
                    .keyboardShortcut(.leftArrow, modifiers: [])
                    #endif
                    Text("\(index + 1) of \(shots.count)").monospacedDigit().foregroundStyle(.secondary)
                    Button { selected = shots[min(shots.count - 1, index + 1)].id } label: {
                        Image(systemName: "chevron.right").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Next screenshot").disabled(index + 1 == shots.count)
                    #if os(macOS)
                    .keyboardShortcut(.rightArrow, modifiers: [])
                    #endif
                }.buttonStyle(.plain)
                if let feedback, current.origin != nil, Feedback.destination(work.session) != nil, image(current) != nil {
                    Button { selected = current.id; editing = current.id } label: {
                        Label("Feedback", systemImage: "pencil.tip")
                    }.buttonStyle(.bordered)
                    if let status = feedback.status(current.id) {
                        Text(status).font(.callout).foregroundStyle(.secondary)
                    }
                }
                if shots.count > 1 {
                    ScrollViewReader { proxy in
                        ScrollView(.horizontal) {
                            LazyHStack(spacing: 10) {
                                ForEach(shots) { shot in
                                    Button { selected = shot.id } label: {
                                        Group {
                                            if let item = image(shot) { item.resizable().scaledToFill() }
                                            else { Image(systemName: "photo") }
                                        }
                                        .frame(width: 52, height: 64)
                                        .clipShape(.rect(cornerRadius: 8))
                                        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(
                                            shot.id == current.id ? Color.primary : .secondary.opacity(0.45),
                                            lineWidth: shot.id == current.id ? 2 : 1) }
                                    }
                                    .buttonStyle(.plain).id(shot.id)
                                    .accessibilityLabel(shot.caption ?? "Screenshot")
                                    .accessibilityAddTraits(shot.id == current.id ? .isSelected : [])
                                }
                            }.padding(.horizontal)
                        }
                        .defaultScrollAnchor(.center, for: .alignment)
                        .scrollIndicators(.hidden)
                        .onChange(of: current.id) {
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { proxy.scrollTo(current.id, anchor: .center) }
                        }
                    }.frame(height: 68)
                }
            }
            .padding(.vertical, 12)
            .onAppear { if selected == nil { selected = first.id } }
            }
        } else {
            ContentUnavailableView("Result no longer available", systemImage: "photo")
        }
    }

    @ViewBuilder private func page(_ shot: Work.Screenshot) -> some View {
        if let item = image(shot) {
            ZoomImage(item: item, label: shot.caption ?? "Screenshot")
        } else {
            #if os(iOS)
            ContentUnavailableView("Waiting for screenshot", systemImage: "icloud", description: Text("The image hasn’t reached this iPhone yet."))
                .task(id: shot.id) { await recover(shot) }
            #else
            ContentUnavailableView("Screenshot unavailable", systemImage: "photo")
            #endif
        }
    }
}

private struct ZoomImage: View {
    let item: Image
    let label: String
    @State private var zoom = false
    var body: some View {
        GeometryReader { size in
            ScrollView(zoom ? [.horizontal, .vertical] : []) {
                item.resizable().scaledToFit().accessibilityLabel(label)
                    .frame(width: size.size.width * (zoom ? 2 : 1), height: size.size.height * (zoom ? 2 : 1))
                    .onTapGesture(count: 2) { zoom.toggle() }
            }
            .defaultScrollAnchor(.center)
            .id(zoom)
            .overlay(alignment: .bottomTrailing) {
                Button { zoom.toggle() } label: {
                    Image(systemName: zoom ? "minus.magnifyingglass" : "plus.magnifyingglass")
                        .frame(width: 44, height: 44).background(.regularMaterial, in: Circle())
                }.buttonStyle(.plain).accessibilityLabel(zoom ? "Zoom out" : "Zoom in").padding(8)
            }
        }.padding(.horizontal, 8)
    }
}

#if os(macOS)
@MainActor enum ResultWindow {
    private static var window: NSWindow?
    static func show(_ item: Work, board: Board) {
        let view = MacGallery(item: item, board: board)
        let panel = window ?? NSWindow(contentRect: .init(x: 0, y: 0, width: 540, height: 680),
            styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.title = item.title
        panel.contentView = NSHostingView(rootView: view)
        panel.contentMinSize = .init(width: 340, height: 360)
        if window == nil { panel.center() }
        window = panel
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
    }
}

private struct MacGallery: View {
    let item: Work
    let board: Board
    var body: some View {
        let shots = item.currentGallery(in: board.work)
        ResultGallery(work: item, feedback: board.feedback, shots: shots) { shot in
            NSImage(contentsOf: board.resultFile(shot)).map { Image(nsImage: $0) }
        }
    }
}
#endif
