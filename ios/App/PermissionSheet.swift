import SwiftUI

struct PermissionSheet: View {
    let model: Model
    let row: Work
    @Environment(\.dismiss) private var dismiss
    @State private var confirmation: ModeReply?

    private var isClaude: Bool { row.provider == .claude }
    private var app: String { isClaude ? "Claude" : "ChatGPT" }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Label {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(row.title).font(.headline)
                            Text(isClaude ? "Claude Code" : "Codex").font(.subheadline).foregroundStyle(.secondary)
                        }
                    } icon: { Image(systemName: "shield").foregroundStyle(.blue) }
                }
                if let request = model.modeRequest, request.session == row.session {
                    Section {
                        HStack(spacing: 12) {
                            ProgressView()
                            Text(request.change == nil ? "Checking with your Mac…" : "Verifying the change…")
                        }
                    }
                } else if let result = model.modeResult, result.session == row.session, let mode = result.mode {
                    TimelineView(.periodic(from: .now, by: 1)) { timeline in
                        if timeline.date >= result.expires {
                            Button("Refresh permissions") { model.checkMode(row) }
                        } else {
                            VStack(spacing: 0) {
                                ForEach(ThreadMode.allCases, id: \.self) { option in
                                    if option != .ask { Divider() }
                                    Button {
                                        if option == .full { confirmation = result }
                                        else { model.chooseMode(option, for: row, offer: result.offer) }
                                    } label: {
                                        HStack {
                                            VStack(alignment: .leading, spacing: 4) {
                                                Text(option.title).font(.headline)
                                                Text(option.explanation).font(.subheadline).foregroundStyle(.secondary)
                                            }
                                            Spacer()
                                            if option == mode {
                                                Image(systemName: "checkmark").foregroundStyle(.blue)
                                            }
                                        }.frame(minHeight: 44).padding(.vertical, 10).contentShape(.rect)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityAddTraits(option == mode ? .isSelected : [])
                                    .disabled(option == mode)
                                }
                            }
                        }
                    }
                    Section {
                        if let message = model.modeMessage { Label(message, systemImage: "checkmark.circle") }
                        Text("Changes apply to future turns of this thread. Pending requests still need an answer.")
                    }.font(.subheadline).foregroundStyle(.secondary)
                } else {
                    Section {
                        Text(model.modeMessage ?? (isClaude
                            ? "Choose a permission mode in Claude. Available modes depend on how this session started."
                            : "Underway can’t change this session directly. Open the conversation and use the permissions control below the composer on your Mac."))
                    }
                }
                Section {
                    if row.link != nil {
                        Button {
                            dismiss()
                            model.open(row)
                        } label: {
                            HStack {
                                Text("Open in " + app)
                                Spacer()
                                Image(systemName: "arrow.up.right")
                            }
                        }
                        .disabled(model.modeRequest?.change != nil)
                    } else {
                        Text("There’s no conversation link for this thread. Open it in " + app + " on your Mac.")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Permissions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() }.disabled(model.modeRequest?.change != nil) }
            .interactiveDismissDisabled(model.modeRequest?.change != nil)
            .alert("Allow Full Access?", isPresented: Binding(get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }), presenting: confirmation) { reply in
                Button("Allow Full Access", role: .destructive) {
                    model.chooseMode(.full, for: row, offer: reply.offer)
                }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("“\(row.title)” will be able to read and change files outside the workspace and use the internet without routine approval. This applies only to this thread.")
            }
        }
        .presentationDetents([.fraction(0.75), .large])
    }
}
