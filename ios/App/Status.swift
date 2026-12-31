import SwiftUI

/// One sentence on whether it works and what to do if not, then the facts behind it.
struct Status: View {
    let model: Model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        let health = model.health
        NavigationStack {
            List {
                Section {
                    HStack(alignment: .top, spacing: 12) {
                        if health.cloud == .looking { ProgressView().frame(width: 28, height: 28) }
                        else { Mark(state: health.isFine ? .done : .stuck, steps: 0, step: 0, size: 28) }
                        Text(health.advice).font(.headline).fixedSize(horizontal: false, vertical: true).padding(.top, 3)
                    }
                    .accessibilityElement(children: .combine)
                    if !health.isAllowed {
                        Button("Open Settings") { URL(string: UIApplication.openSettingsURLString).map { openURL($0) } }
                    }
                }
                Section {
                    fact("iCloud", health.cloud.words)
                    fact("Your Mac", health.hasMac ? "Found" : "Not found yet")
                    fact("Live Activities", health.isAllowed ? "Allowed" : "Off")
                    fact("Mac can reach this iPhone", health.isTold ? "Yes" : "Not yet")
                    fact("Card", health.showing.words)
                    if health.showing == .card { fact("Card can be read", health.opened.map { $0 ? "Yes" : "No" } ?? "Not known yet") }
                }
                if let timings = model.taskTimings {
                    Section {
                        ForEach(timings.rows, id: \.label) { row in
                            fact(row.label, row.value).monospacedDigit()
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel(Text(row.label + ", " + row.value))
                        }
                    } header: { Text("Task timings · 7-day median") }
                      footer: { Text(TaskTimings.explanation) }
                }
                Section {
                    LabeledContent("Last checked") {
                        if let time = model.lookedAt { Text(time, format: .dateTime.hour().minute().second()).monospacedDigit() } else { Text("Not yet") }
                    }
                    if let trouble = model.trouble {
                        VStack(alignment: .leading, spacing: 4) {
                            LabeledContent("Last problem") { Text(trouble.time, format: .dateTime.hour().minute()) }
                            Text(trouble.text).font(.footnote).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                    } else { fact("Last problem", "None since opening") }
                    fact("Version", "\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?")")
                }
            }
            .navigationTitle("Status").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .preferredColorScheme(.dark)
        .task { while !Task.isCancelled { await model.check(); try? await Task.sleep(for: .seconds(2)) } }
    }

    private func fact(_ name: String, _ value: String) -> some View { LabeledContent(name, value: value) }
}

private extension Health.Cloud {
    var words: String { switch self { case .looking: "Checking"; case .fine: "Connected"; case .noAccount: "Not signed in"; case .offline: "Can’t be reached" } }
}

private extension Health.Showing {
    var words: String { switch self { case .none: "Not showing"; case .hidden: "Put away for today"; case .card: "On the Lock Screen" } }
}
