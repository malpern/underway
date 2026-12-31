import SwiftUI

struct WorkList: View {
    let model: Model
    @State private var destinationChat: ConversationInfo?
    @State private var celebrating: UUID?
    @State private var previousScope: ReviewedScope?
    @State private var showConversations = false
    private enum ReviewMode { case task, chat, draft }
    @State private var reviewMode = ReviewMode.task
    @State private var chatPreviewID: UUID?
    @State private var moreOptions = false
    @State private var includeFile = false
    @State private var selected: Set<Int> = []
    @State private var handoff: Work?
    @State private var result: Work?
    @State private var permissions: Work?
    @State private var offersExpanded = false
    @State private var pausedExpanded = false
    @State private var expanded = false
    @State private var showingRecent = false
    @State private var isCheckingStatus = false
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        NavigationStack {
            List {
                if model.isolatedPending?.action == "takeover" {
                    Section("Task handoff") {
                        HandoffStatus(model: model, message: model.taskProgress ?? "Waiting for Mac confirmation…")
                        Button("Stop handoff", role: .destructive) { model.stopTask() }.disabled(model.stoppingTask)
                    }
                }
                Group {
                    if model.reach == .offline, !model.work.isEmpty {
                        Label("Offline. This may be out of date.", systemImage: "wifi.slash").font(.subheadline).foregroundStyle(.secondary)
                    }
                    if model.isPartial, !model.work.isEmpty {
                        Text("Little Herd isn’t answering on your Mac, so some tasks may be missing.").font(.subheadline).foregroundStyle(.secondary)
                    }
                    if model.supportsContinuity {
                        TimelineView(.periodic(from: .now, by: 20)) { tick in
                            let offered = model.work.filter { model.capacity($0, at: tick.date) != nil }
                            if !offered.isEmpty {
                                VStack(alignment: .leading, spacing: 8) {
                                    if offered.count > 1 {
                                        Button {
                                            offersExpanded.toggle()
                                        } label: {
                                            HStack {
                                                Label("Handoffs available · \(offered.count)", systemImage: "arrow.left.arrow.right")
                                                    .foregroundStyle(Tint.amber)
                                                Spacer()
                                                Image(systemName: offersExpanded ? "chevron.up" : "chevron.down")
                                                    .foregroundStyle(.secondary)
                                            }.contentShape(.rect)
                                        }.buttonStyle(.plain)
                                        .accessibilityValue(offersExpanded ? "Expanded" : "Collapsed")
                                    }
                                    if offered.count == 1 || offersExpanded {
                                        ForEach(offered) { item in
                                            if let offer = model.capacity(item, at: tick.date) {
                                                Button { showHandoff(item) } label: {
                                                    OfferRow(item: item, offer: offer)
                                                }.buttonStyle(.plain).accessibilityIdentifier("capacity-offer")
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                    let completed = model.completed
                    let paused = model.paused
                    rows(model.work.filter { !completed.contains($0) && !paused.contains($0) })
                    if let latest = paused.first {
                        Button {
                            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { pausedExpanded.toggle() }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "pause.circle").foregroundStyle(.secondary).font(.title2)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Paused · \(paused.count)").font(.headline)
                                    if !pausedExpanded {
                                        TimelineView(.periodic(from: .now, by: 60)) { tick in
                                            Text(Work.pauseSummary(paused, at: tick.date) ?? latest.pauseDetail(at: tick.date))
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                }
                                Spacer()
                                Image(systemName: pausedExpanded ? "chevron.up" : "chevron.down").foregroundStyle(.secondary)
                            }.frame(minHeight: 44).contentShape(.rect)
                        }
                        .buttonStyle(Opens())
                        .accessibilityIdentifier("paused-group")
                        .accessibilityValue(pausedExpanded ? "Expanded" : "Collapsed")
                        .swipeActions(edge: .trailing) {
                            if model.supportsGroups {
                                Button(paused.count == 1 ? "Dismiss" : "Dismiss all \(paused.count)", systemImage: "xmark") {
                                    model.clearPaused(paused)
                                }.tint(.gray)
                            }
                        }
                        if pausedExpanded { rows(paused) }
                    }
                    if let latest = completed.first {
                        Button {
                            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { expanded.toggle() }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).font(.title2)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Completed · \(completed.count)").font(.headline)
                                    if !expanded { Text(latest.title).foregroundStyle(.secondary).lineLimit(1) }
                                }
                                Spacer()
                                Image(systemName: expanded ? "chevron.up" : "chevron.down").foregroundStyle(.secondary)
                            }.frame(minHeight: 44).contentShape(.rect)
                        }
                        .buttonStyle(Opens())
                        .accessibilityValue(expanded ? "Expanded" : "Collapsed")
                        .swipeActions(edge: .trailing) {
                            if model.supportsGroups {
                                Button("Dismiss all \(completed.count)", systemImage: "xmark") {
                                    model.clearCompleted(completed)
                                }.tint(.gray)
                            }
                        }
                        if expanded { rows(completed) }
                    }
                }
                .listRowBackground(Color.black)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 15, leading: 20, bottom: 15, trailing: 20))
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .overlay { if model.work.isEmpty && model.isolatedPending?.action != "takeover" { Nothing(model: model) } }
            .background(.black)
            .navigationTitle("Underway")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        if model.supportsContinuity {
                            Button("Handoff conversations", systemImage: "bubble.left.and.bubble.right") {
                                showConversations = true
                            }.disabled(model.isolatedPending != nil)
                        }
                        if model.reach == .fine {
                            Toggle("Show the card today", systemImage: "platter.filled.top.iphone", isOn: Binding { !model.isHidden } set: { model.showCard($0) })
                        }
                        let successes = model.work.filter(\.isSuccess)
                        if model.supportsGroups && !successes.isEmpty {
                            Button("Clear completed", systemImage: "checkmark.circle") { model.clearCompleted(successes) }
                        }
                        Button("Recently Dismissed", systemImage: "clock.arrow.circlepath") { showingRecent = true }
                            .disabled(model.recent.isEmpty)
                        Button("Status", systemImage: "checkmark.circle") { isCheckingStatus = true }
                    } label: { Label("Options", systemImage: "ellipsis") }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if let undo = model.undo {
                    HStack {
                        Text(undo.count == 1 ? "Dismissed “\(undo[0].title)”" : "Dismissed \(undo.count) tasks").lineLimit(1)
                        Spacer()
                        Button("Undo") { model.restore(undo) }.fontWeight(.semibold).frame(minHeight: 44)
                    }
                    .padding(.horizontal, 20).padding(.vertical, 4)
                    .glassEffect().padding(.horizontal, 16).padding(.bottom, 8)
                    .transition(.opacity)
                } else if model.isHidden, model.reach == .fine {
                    Button("Show the card again") { model.showCard(true) }.buttonStyle(.glass).controlSize(.large).padding(.bottom, 8)
                }
            }
        }
        .animation(reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.38, dampingFraction: 1), value: model.work)
        .alert(model.note?.title ?? "", isPresented: Binding { model.note != nil } set: { if !$0 { model.note = nil } }) {} message: { Text(model.note?.text ?? "") }
        .sheet(isPresented: $isCheckingStatus) { Status(model: model) }
        .sheet(isPresented: $showConversations) {
            NavigationStack {
                ConversationList(model: model)
                    .toolbar { Button("Done") { showConversations = false } }
            }
        }
        .sheet(item: $destinationChat) { info in
            NavigationStack {
                Dialogue(model: model, initial: info)
                    .toolbar { Button("Done") { destinationChat = nil } }
            }
        }
        .sheet(item: $handoff) { row in
            NavigationStack {
                Group {
                    if compact(row) { transfer(row) }
                    else { detail(row) }
                }
                .navigationTitle(compact(row) ? row.title : "Handoff")
                .onChange(of: model.arrival) { _, id in
                    if let id, model.isolatedReply?.id == id, model.successor(row) != nil {
                        withAnimation(reduceMotion ? nil : .snappy(duration: 0.28)) { celebrating = id }
                    }
                }
                .sensoryFeedback(.success, trigger: celebrating) { _, next in next != nil }
                .task(id: celebrating) {
                    guard let id = celebrating, id == model.isolatedReply?.id else { return }
                    try? await Task.sleep(for: .milliseconds(UIAccessibility.isVoiceOverRunning ? 3500 : 1400))
                    guard !Task.isCancelled, handoff?.id == row.id, model.isolatedReply?.id == id,
                          model.successor(row) != nil else { return }
                    handoff = nil
                }
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    if reviewMode == .task, model.isolatedPending == nil,
                       let reply = model.isolatedReply, reply.session == row.session,
                       reply.result.taskFiles != nil || reply.result.projects != nil {
                        ToolbarItem(placement: .topBarLeading) {
                            Menu("More options", systemImage: "ellipsis.circle") {
                                if model.supportsContinuity {
                                    Button("Conversation only", systemImage: "bubble.left") { reviewChat(row) }
                                }
                                if model.capacity(row, at: Date()) != nil {
                                    Button("Keep working") { model.decline(row, wait: false) }
                                    Button("Wait for reset") { model.decline(row, wait: true) }
                                }
                                Button("Draft or local recovery") {
                                    model.clearDraft()
                                    moreOptions = true
                                }
                            }
                        }
                    }
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { handoff = nil } }
                }
            }
            .presentationDetents(compact(row) ? [.height(model.isolatedPending?.action == "takeover" || celebrating != nil ? 320 : 500), .large] : [.large])
            .presentationDragIndicator(.visible)
        }
        .sheet(item: $result) { item in
            NavigationStack {
                let current = item.currentGallery(in: model.work)
                ResultGallery(shots: current, recover: model.recover) { shot in
                    model.pictures[shot.key].map { Image(uiImage: $0) }
                }
                .navigationTitle(item.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Done") { result = nil } }
            }
        }
        .sheet(item: $permissions) { row in
            PermissionSheet(model: model, row: row)
        }
        .sheet(isPresented: $showingRecent) {
            NavigationStack {
                List {
                    Section {
                        ForEach(model.recent) { change in
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(change.title).font(.headline)
                                    Text(change.date, style: .relative).foregroundStyle(.secondary).font(.subheadline)
                                }
                                Spacer()
                                Button("Restore") {
                                    model.restore(change)
                                    if model.recent.isEmpty { showingRecent = false }
                                }.buttonStyle(.borderless).frame(minHeight: 44)
                            }
                        }
                    } footer: {
                        Text("Dismissed threads stay here for up to 24 hours. Results expire 24 hours after completion. Restoring a result won’t restart work.")
                    }
                }
                .navigationTitle("Recently Dismissed")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Done") { showingRecent = false } }
            }
        }
        .onChange(of: model.completed.isEmpty) { if model.completed.isEmpty { expanded = false } }
        .sensoryFeedback(.impact(weight: .light), trigger: model.dismissed)
        .sensoryFeedback(.success, trigger: model.landed)
        .sensoryFeedback(.error, trigger: model.failed)
        .task(id: phase == .active) { if phase == .active { await model.follow() } }
    }

    private func compact(_ row: Work) -> Bool {
        guard reviewMode == .task, model.supportsTask else { return false }
        if let pending = model.isolatedPending {
            return pending.session == row.session && pending.taskMode == true
        }
        guard let reply = model.isolatedReply, reply.session == row.session else { return false }
        return reply.result.taskFiles != nil || (celebrating == reply.id && model.successor(row) != nil)
    }

    private func transfer(_ row: Work) -> some View {
        let destination = row.provider == .claude ? "Codex" : "Claude"
        let pending = model.isolatedPending
        let reply = model.isolatedReply
        let arrived = reply != nil && model.arrival == reply?.id && model.successor(row) != nil
        return ScrollView {
            VStack(spacing: 16) {
                TransferRoute(row: row, offer: model.capacity(row, at: Date()), busy: pending != nil, arrived: arrived)
                if arrived {
                    Text("Continued in \(destination)").font(.title2.bold())
                        .onAppear { UIAccessibility.post(notification: .announcement, argument: "Continued in " + destination) }
                    Text(reply?.result.changed?.isEmpty == true ? "No changes · Tests haven’t run" : "Tests haven’t run")
                        .font(.footnote).foregroundStyle(.secondary)
                } else if let pending {
                    HandoffStatus(model: model, message: pending.action == "preview" ? "Preparing on Mac…" :
                        (model.taskProgress ?? "Waiting for Mac…"), showSpinner: false)
                    if pending.action == "takeover" {
                        Button("Stop handoff", role: .destructive) { model.stopTask() }.disabled(model.stoppingTask)
                    }
                } else if let reply, let files = reply.result.taskFiles {
                    TaskConsent(model: model, reply: reply, destination: destination, files: files, previous: previousScope) { scope in
                        previousScope = scope
                        model.isolated(row, includeFile: true, projectKey: reply.result.projectKey, taskMode: true)
                    }.id(reply.id)
                }
            }.padding(.horizontal, 22).padding(.vertical, 12).frame(maxWidth: .infinity)
        }.scrollBounceBehavior(.basedOnSize)
    }

    private func detail(_ row: Work) -> some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(row.title).font(.headline)
                    if let offer = model.capacity(row, at: Date()), model.isolatedReply?.result.taskSummary == nil,
                       model.isolatedReply?.result.chat == nil {
                        if reviewMode == .task && model.supportsTask {
                            let from = row.provider == .claude ? "Claude" : "Codex"
                            let to = row.provider == .claude ? "Codex" : "Claude"
                            Text("\(from) \(offer.remaining.formatted())% → \(to) \(offer.alternate.formatted())%")
                                .foregroundStyle(.secondary).font(.subheadline)
                        } else {
                            Text(row.provider == .claude ? "Claude → Codex" : "Codex → Claude")
                                .font(.subheadline).foregroundStyle(.secondary)
                            CapacityLine(row: row, offer: offer)
                        }
                        if offer.remaining <= 2 {
                            Text("Save progress and stop safely before handing off edits.").font(.footnote)
                        }
                    } else {
                        Text(row.provider == .claude ? "Claude → Codex" : "Codex → Claude")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
            if let message = model.isolatedMessage, model.isolatedReply?.result.scope == nil {
                Section { Text(verbatim: message).foregroundStyle(.secondary) }
            }
            if model.supportsIsolation || model.isolatedPending?.action == "takeover" {
                isolatedSection(row)
            } else {
                recoverySection(row)
            }
        }
        .listSectionSpacing(12)
    }

    private func canPrepare(_ row: Work) -> Bool {
        row.state == .working && row.provider != nil && row.place == nil && row.isCompacting != true &&
            row.question == nil && model.checkpoint == nil
    }

    private func recoverySection(_ row: Work) -> some View {
        Section("Local recovery") {
            Text("Save the branch, commit and names of changed files on your Mac. Your conversation stays where it is.")
            if let pending = model.checkpoint {
                Text(pending.session == row.session ? "Waiting for the Mac…" : "Another checkpoint is in progress.")
            } else if let message = model.checkpointMessage {
                Text(message)
            } else {
                Button("Prepare checkpoint on Mac") { model.prepare(row) }
                    .disabled(model.isolatedPending != nil || model.isolatedReply?.result.scope != nil)
            }
        }
    }

    @ViewBuilder
    private func isolatedSection(_ row: Work) -> some View {
        let destination = row.provider == .claude ? "Codex" : "Claude"
        if let pending = model.isolatedPending, !["respond","open","recover","conversations"].contains(pending.action) {
            Section {
                HandoffStatus(model: model, message: pending.session != row.session ? "Another request is in progress." :
                     ["keep","wait"].contains(pending.action) ? "Saving your choice…" :
                     pending.action == "takeover" ? (model.taskProgress ?? "Waiting for the Mac to accept the task…") :
                     pending.action == "preview" ? "Getting a private preview over iCloud…" :
                     pending.action == "apply" ? "Checking the original task and applying the approved edit…" :
                     "Waiting for the Mac and \(destination)…")
                if pending.session == row.session && pending.action == "takeover" {
                    Button("Stop handoff", role: .destructive) { model.stopTask() }.disabled(model.stoppingTask)
                    Text("Stopping preserves changes already applied.")
                }
            }
        } else if let reply = model.isolatedReply, reply.session == row.session,
                  let summary = reply.result.taskSummary {
            let changes = reply.result.changed ?? []
            Section(reply.result.finished == true ? (changes.isEmpty ? "No changes" : "Changes applied") : "Task stopped") {
                if let info = reply.result.chatRef {
                    NavigationLink("Open conversation") { Dialogue(model: model, initial: info) }
                }
                Text(verbatim: summary).textSelection(.enabled)
                ForEach(changes, id: \.self) { name in Text(verbatim: name) }
                Text("Tests haven’t run. Check the working tree before resuming the original conversation.")
                Button("Review current work") { reviewTask(row) }
            }
        } else if let reply = model.isolatedReply, reply.session == row.session,
                  let chat = reply.result.chat {
            Section("Conversation only · No edits") {
                NavigationLink("Open conversation") { Dialogue(model: model, initial: chat.info) }
                Text("Find this chat in Handoff conversations. No files were changed.")
                Button("Review current work") { reviewTask(row) }
            }
        } else if reviewMode == .task, let reply = model.isolatedReply, reply.session == row.session,
                  let files = reply.result.taskFiles {
            TaskConsent(model: model, reply: reply, destination: destination, files: files, previous: previousScope) { scope in
                previousScope = scope
                model.isolated(row, includeFile: true, projectKey: reply.result.projectKey, taskMode: true)
            }.id(reply.id)
        } else if reviewMode == .task, let reply = model.isolatedReply, reply.session == row.session,
                  let projects = reply.result.projects, !projects.isEmpty {
            Section("Choose the personal project for this task") {
                ForEach(projects.keys.sorted(), id: \.self) { key in
                    Button { model.isolated(row, includeFile: true, projectKey: key, taskMode: true) } label: {
                        Text(verbatim: projects[key] ?? "")
                    }
                }
            }
        } else if let reply = model.isolatedReply, reply.session == row.session,
                  let file = reply.result.applied {
            Section("Edit applied") {
                Label(file, systemImage: "checkmark.circle").foregroundStyle(.green)
                Text("The Mac verified this edit from \(destination). Tests haven’t run. The original conversation is still available.")
                Button("Review next change") {
                    selected = []
                    includeFile = true
                    model.clearDraft()
                }
            }
        } else if let reply = model.isolatedReply, reply.session == row.session,
                  let answer = reply.result.answer {
            Section("Saved draft from \(destination)") {
                Text(verbatim: answer).textSelection(.enabled)
                if let edit = reply.result.edit {
                    NavigationLink("Review edit") {
                        ConfirmEdit(model: model, reply: reply, edit: edit, task: row.title)
                    }
                    if let message = model.isolatedMessage { Text(verbatim: message) }
                } else {
                    Text("This draft is separate from your original conversation.").foregroundStyle(.secondary)
                }
                Button("Review current work") {
                    selected = []
                    includeFile = false
                    model.clearDraft()
                }
            }
        } else if reviewMode != .task, let reply = model.isolatedReply, reply.session == row.session,
                  let items = reply.result.excerpts, let source = reply.result.source,
                  let target = reply.result.destination {
            Section(reviewMode == .chat ? "Conversation only · No edits" : "Draft only") {
                if let project = reply.result.project { Text(verbatim: project).font(.headline) }
                Text(verbatim: source + " → " + target)
                Text("Personal work only. Select at least one request.").font(.footnote)
            }
            if let projects = reply.result.projects, !projects.isEmpty {
                Section("Choose the project for this task") {
                    Text("Only choose a personal project that belongs to this conversation. The Mac will prepare a new preview.")
                    ForEach(projects.keys.sorted(), id: \.self) { key in
                        Button {
                            selected = []
                            includeFile = true
                            model.isolated(row, includeFile: true, projectKey: key)
                        } label: {
                            Text(verbatim: projects[key] ?? "")
                        }
                    }
                }
            }
            if let files = reply.result.files, files.count > 1 {
                Section {
                    Menu("Preview another file") {
                        ForEach(files.keys.sorted(), id: \.self) { key in
                            Button {
                                selected = []
                                model.isolated(row, includeFile: true, projectKey: reply.result.projectKey, fileKey: key)
                            } label: { Text(verbatim: files[key] ?? "") }
                        }
                    }
                }
            }
            Section("Share with \(destination)") {
                if includeFile && reply.result.projects == nil && !items.contains(where: { $0.hasPrefix("Source file ") }) {
                    Text("No eligible changed file was found.").foregroundStyle(.secondary)
                }
                ForEach(items.indices, id: \.self) { index in
                    Toggle(isOn: Binding { selected.contains(index) } set: { include in
                        if include { selected.insert(index) } else { selected.remove(index) }
                    }) {
                        Text(verbatim: items[index]).fixedSize(horizontal: false, vertical: true)
                    }.accessibilityIdentifier("excerpt-\(index)")
                }
            }
            Section {
                if let message = model.isolatedMessage { Text(verbatim: message).foregroundStyle(.secondary) }
                let needsRequest = !items.indices.contains { selected.contains($0) && items[$0].hasPrefix("Request\n") }
                Text("Only selected text is shared. Extra usage may apply.").font(.footnote)
                if reviewMode == .chat {
                    Text("No edits. Your Mac keeps the chat for seven days after the last reply. Follow-ups share it with the same account.").font(.footnote)
                    Button("Start chat with \(destination)") {
                        model.isolated(row, selected: selected.sorted(), conversation: true)
                    }.disabled(needsRequest || !model.supportsContinuity)
                        .accessibilityIdentifier("start-chat")
                } else if reviewMode == .draft {
                    Text("Any proposed edit needs separate approval.")
                    Button("Request draft from \(destination)") { model.isolated(row, selected: selected.sorted(), includeFile: includeFile) }
                        .disabled(needsRequest)
                }
                Button("Keep working", role: .cancel) { if model.capacity(row, at: Date()) != nil { model.decline(row, wait: false) }; handoff = nil }
            }
        } else {
            handoffChoices(row, destination: destination)
        }
    }

    @ViewBuilder
    private func handoffChoices(_ row: Work, destination: String) -> some View {
        let hasChoices = model.supportsTask || model.supportsContinuity
        if hasChoices {
            Section {
                if model.supportsTask {
                    Button("Review entire task") { reviewTask(row) }
                }
                if model.supportsContinuity {
                    Button("Conversation only") { reviewChat(row) }
                }
            } footer: {
                Text("Review privately over iCloud. Chat cannot edit files.")
            }.disabled(model.checkpoint != nil)
        }
        if model.capacity(row, at: Date()) != nil {
            Section {
                Button("Keep working") { model.decline(row, wait: false) }
                Button("Wait for reset") { model.decline(row, wait: true) }
            }
        }
        if hasChoices {
            Section {
                Button { moreOptions.toggle() } label: {
                    Label("More options", systemImage: moreOptions ? "chevron.up" : "chevron.down")
                }.accessibilityValue(moreOptions ? "Expanded" : "Collapsed")
            }
        }
        if !hasChoices || moreOptions {
            Section("Draft from \(destination)") {
                Toggle("Preview a changed file", isOn: $includeFile)
                    .accessibilityIdentifier("preview-file")
                Text("Review privately over iCloud. Check for sensitive text before sharing. Edits need separate approval.")
                Button("Review draft") {
                    reviewMode = .draft
                    selected = []
                    model.isolated(row, includeFile: includeFile)
                }.disabled(model.checkpoint != nil)
            }
            recoverySection(row)
        }
    }

    private func reviewChat(_ row: Work) {
        reviewMode = .chat
        selected = []
        includeFile = false
        model.isolated(row)
        chatPreviewID = model.isolatedPending?.id
    }

    private func reviewTask(_ row: Work) {
        model.clearDraft()
        reviewMode = .task
        if model.supportsTask && model.supportsIsolation && model.checkpoint == nil && model.isolatedPending == nil {
            model.isolated(row, includeFile: true, taskMode: true)
        }
    }

    private func showHandoff(_ row: Work) {
        reviewMode = .task
        moreOptions = false
        selected = []
        includeFile = false
        model.presentCheckpoint(row)
        celebrating = nil
        previousScope = nil
        handoff = row
        if let pending = model.isolatedPending, pending.session == row.session, pending.action == "preview" {
            // Chat and draft previews share the wire format. Only the exact
            // request opened as a chat can return to that mode.
            includeFile = pending.includeFile
            reviewMode = pending.taskMode == true ? .task : (pending.id == chatPreviewID ? .chat : .draft)
        } else if model.isolatedReply == nil, model.isolatedMessage == nil {
            reviewTask(row)
        }
    }

    private func rows(_ items: [Work]) -> some View {
        ForEach(items) { work in
            VStack(alignment: .leading, spacing: 0) {
                if work.state == .needsYou, let question = work.question { Ask(model: model, work: work, question: question) }
                else if let chat = model.successor(work) {
                    Button {
                        destinationChat = chat
                    } label: {
                        HStack(spacing: 12) {
                            ProviderMark(claude: chat.provider == "claude", capacity: nil, size: 42)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(work.title).font(.headline)
                                Text("\(chat.agent) · Follow-up chat").foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(.secondary)
                        }.frame(minHeight: 44).contentShape(.rect)
                    }.buttonStyle(.plain).accessibilityIdentifier("successor-row")
                } else {
                    HStack(spacing: 4) {
                        Row(work: work)
                            .contentShape(.rect)
                            .onTapGesture { model.open(work) }
                            .accessibilityAddTraits(.isButton)
                            .accessibilityAction { model.open(work) }
                            .accessibilityHint(work.link == nil ? "Explains why this conversation can’t open" : "Opens the conversation")
                        if work.isPaused && canPrepare(work) {
                            Button("Handoff") { showHandoff(work) }
                                .font(.subheadline.weight(.medium)).frame(minHeight: 44)
                                .buttonStyle(.borderless).tint(.white.opacity(0.85))
                                .padding(.leading, 8)
                        }
                        if work.block != nil {
                            Button { model.dismiss(work) } label: {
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
                if !work.gallery.isEmpty {
                    Button { result = work } label: {
                        Label("See Result", systemImage: "photo.on.rectangle")
                            .font(.subheadline.weight(.medium))
                            .padding(.horizontal, 13).padding(.vertical, 7)
                            .background(.white.opacity(0.1), in: Capsule())
                            .frame(minHeight: 44)
                    }
                    .buttonStyle(.borderless).tint(.primary)
                    .padding(.leading, 48).padding(.top, 4)
                    .accessibilityValue("\(work.gallery.count) screenshots")
                }
            }
            .accessibilityActions {
                if canPrepare(work) {
                    Button("Handoff") { showHandoff(work) }
                }
            }
            .contextMenu {
                if model.successor(work) != nil {
                    Button("Original conversation", systemImage: "bubble.left") { model.open(work) }
                }
                if canPrepare(work) {
                    Button("Handoff", systemImage: "arrow.left.arrow.right") { showHandoff(work) }
                }
            }
            .swipeActions(edge: .leading, allowsFullSwipe: false) {
                if canPrepare(work) {
                    Button("Handoff", systemImage: "arrow.left.arrow.right") { showHandoff(work) }.tint(.gray)
                }
                if work.provider != nil {
                    Button(model.successor(work) == nil ? "Permissions" : "Original permissions", systemImage: "shield") {
                        model.checkMode(work)
                        permissions = work
                    }.tint(.blue)
                }
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                if model.canDismiss(work) {
                    Button("Dismiss", systemImage: "xmark") { model.dismiss(work) }
                        .tint(.gray)
                }
            }
        }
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

private struct HandoffStatus: View {
    let model: Model
    let message: String
    var showSpinner = true
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if showSpinner && model.isolatedPending != nil { ProgressView().controlSize(.small).accessibilityHidden(true) }
            Text(verbatim: message)
            if let work = model.pendingEstimate {
                Spacer(minLength: 0)
                TimelineView(.periodic(from: .now, by: 1)) { tick in
                    Text(work.timeLabel(at: tick.date, compact: size >= .xLarge))
                        .font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
                        .fixedSize().accessibilityLabel(work.timeLabel(at: tick.date, spoken: true))
                }
            }
        }
    }
}

private struct Opens: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.contentShape(.rect).opacity(configuration.isPressed ? 0.55 : 1).animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

struct Row: View {
    @Environment(\.dynamicTypeSize) private var textSize
    let work: Work
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            if let request = work.request {
                VStack(alignment: .leading, spacing: 5) {
                    RequestHeading(title: work.title, request: request)
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(work.approvalDetail ?? work.subtitle(at: context.date))
                        Spacer(minLength: 0)
                    }.font(.subheadline)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            } else {
                ordinary(at: context.date)
            }
        }
    }

    private func ordinary(at now: Date) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 12) {
                Mark(state: work.state, steps: work.steps.count, step: work.step, size: 36, isYourTurn: !work.isRunning, isPaused: work.isPaused)
                VStack(alignment: .leading, spacing: 2) {
                    Text(work.title).font(.headline)
                    Text(work.subtitle(at: now)).font(.subheadline).foregroundStyle(.white.opacity(work.state == .working ? 0.65 : 0.92))
                }
                Spacer(minLength: 0)
                if work.showsEstimate(at: now) || work.state == .done {
                    Text(work.timeLabel(at: now, compact: textSize >= .xLarge))
                        .font(.subheadline).monospacedDigit().foregroundStyle(.white.opacity(0.65))
                        .fixedSize().accessibilityLabel(work.timeLabel(at: now, spoken: true))
                }
            }
            .accessibilityElement(children: .combine)
            if work.isRunning, !work.steps.isEmpty { StepBar(steps: work.steps, step: work.step) }
        }
    }
}

private struct RequestHeading: View {
    let title: String
    let request: Work.Request
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        ViewThatFits(in: .horizontal) {
            if !textSize.isAccessibilitySize {
                HStack(spacing: 10) {
                    Text(title).font(.headline).lineLimit(1).frame(minWidth: 100, idealWidth: 120, maxWidth: .infinity, alignment: .leading)
                    RequestBadge(request: request).fixedSize()
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.headline)
                RequestBadge(request: request)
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
                if model.sending?.question == question.id {
                    Text(work.title).font(.headline)
                } else {
                    RequestHeading(title: work.title, request: .answer)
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

private struct ConfirmEdit: View {
    let model: Model
    let reply: IsolatedReply
    let edit: ReviewedEdit
    let task: String
    @State private var stopped = false
    @State private var confirming = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            Section {
                Text(verbatim: task).font(.headline)
                Text(verbatim: edit.source + " → " + edit.destination)
                Text(verbatim: edit.project + "/" + edit.file)
            }
            Section("Current file") { code(edit.before) }
            Section("Proposed file") { code(edit.after) }
            Section {
                if model.canApply(reply) {
                    Toggle("I stopped the original agent and checked that no other work is running here.", isOn: $stopped)
                        .accessibilityIdentifier("source-stopped")
                    Button("Apply reviewed edit") { confirming = true }
                        .disabled(!stopped)
                } else {
                    Text("Wait for the original task to stop and resolve any pending questions. If your Mac or task changed, review again.")
                }
            } footer: {
                Text("This replaces only the file shown. It doesn’t stop the original agent for you. Keep it paused until you finish. Each further edit needs approval.")
            }
        }
        .navigationTitle("Review edit")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: model.canApply(reply)) { _, ready in
            if !ready { stopped = false; confirming = false }
        }
        .alert("Replace this file?", isPresented: $confirming) {
            Button("Replace file", role: .destructive) {
                guard stopped else { return }
                model.confirmStopAndApply(reply)
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(verbatim: edit.project + "/" + edit.file + "\nThe Mac will recheck the task and save the original before replacing it.")
        }
    }

    private func code(_ value: String) -> some View {
        Text(verbatim: value).font(.system(.body, design: .monospaced))
            .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
    }
}

private struct ReviewedScope {
    let files: Set<String>
    let excerpts: Set<String>
    let saveChat: Bool
}

private struct TaskConsent: View {
    let model: Model
    let reply: IsolatedReply
    let destination: String
    let files: [String]
    let previous: ReviewedScope?
    let refresh: (ReviewedScope) -> Void
    @State private var expired = false
    @State private var selection: Set<Int>?
    @State private var exclusions: Set<Int>?
    @State private var saveChoice: Bool?
    private var saveChat: Bool { saveChoice ?? previous?.saveChat ?? true }
    private var excluded: Set<Int> {
        if let exclusions { return exclusions }
        guard let previous else { return [] }
        return Set(files.indices.filter { !previous.files.contains(files[$0]) })
    }

    private var items: [String] { reply.result.excerpts ?? [] }
    private var selected: Set<Int> {
        if let selection { return selection }
        if let previous { return Set(items.indices.filter { previous.excerpts.contains(items[$0]) }) }
        guard let index = items.lastIndex(where: { $0.hasPrefix("Request\n") }) else { return [] }
        return [index]
    }
    private var ready: Bool {
        !expired && model.canApply(reply) && excluded.count < files.count &&
        selected.contains { items[$0].hasPrefix("Request\n") }
    }

    var body: some View {
        let result = reply.result
        let count = files.count - excluded.count
        let title = [result.project, result.branch].compactMap { $0 }.joined(separator: " · ")
        let identity = [result.source, result.destination].compactMap { $0 }.joined(separator: " → ")
        VStack(spacing: 12) {
            VStack(spacing: 4) {
                Text(verbatim: title).font(.headline)
                Text(verbatim: identity).font(.caption).foregroundStyle(.secondary)
            }
            HStack(spacing: 10) {
                NavigationLink {
                    List(files.indices, id: \.self) { index in
                        Toggle(isOn: Binding { !excluded.contains(index) } set: { on in
                            var next = excluded
                            if on { next.remove(index) } else { next.insert(index) }
                            exclusions = next
                        }) { Text(verbatim: files[index]) }.accessibilityIdentifier("task-file-\(index)")
                    }.navigationTitle("Included files")
                } label: {
                    Label("\(count) files", systemImage: "folder").frame(minHeight: 32)
                }.accessibilityIdentifier("task-files")
                NavigationLink {
                    List {
                        Section("Share at least one request") {
                            ForEach(items.indices, id: \.self) { index in
                                Toggle(isOn: Binding { selected.contains(index) } set: { on in
                                    var next = selected
                                    if on { next.insert(index) } else { next.remove(index) }
                                    selection = next
                                }) { Text(verbatim: items[index]) }.accessibilityIdentifier("task-excerpt-\(index)")
                            }
                        }
                        if model.supportsContinuity {
                            Toggle("Save a follow-up chat", isOn: Binding { saveChat } set: { saveChoice = $0 })
                            Text("Seven days on your Mac. Chat can’t edit files.")
                        }
                        Text("Up to 64 files in 12 steps or 10 minutes. No shell, tests or deployments.")
                    }.navigationTitle("Shared context")
                } label: {
                    Label(selected.isEmpty ? "Choose request" : "Context · \(selected.count)", systemImage: "text.bubble")
                        .frame(minHeight: 32)
                }
            }.buttonStyle(.bordered).buttonBorderShape(.capsule).tint(.primary).font(.subheadline)
            ForEach(selected.sorted(), id: \.self) { index in
                Text(verbatim: items[index].hasPrefix("Request\n") ? String(items[index].dropFirst(8)) : items[index])
                    .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let seconds = result.previewExpiresAt {
                let deadline = Date(timeIntervalSince1970: seconds)
                TimelineView(.periodic(from: .now, by: 1)) { tick in
                    if tick.date >= deadline {
                        Button("Review again") {
                            refresh(ReviewedScope(files: Set(files.indices.filter { !excluded.contains($0) }.map { files[$0] }),
                                                  excerpts: Set(selected.map { items[$0] }), saveChat: saveChat))
                        }.accessibilityIdentifier("task-refresh")
                            .onAppear { expired = true }
                    } else if deadline.timeIntervalSince(tick.date) < 60 {
                        Text("Review expires in \(deadline, style: .timer)").font(.caption).monospacedDigit()
                    }
                }
            }
            if !model.canApply(reply) { Text("Reopen when the Mac is online and the task is idle.").font(.footnote) }
            VStack(spacing: 3) {
                Text("Personal · Edit files and add source · May use paid credit")
                if saveChat && model.supportsContinuity {
                    Text("Shares context · Saves chat on Mac for 7 days")
                }
            }.font(.caption).foregroundStyle(.secondary)
            Text("I confirm the original agent and other operations will remain stopped.").font(.footnote.weight(.medium))
            Button {
                if ready { model.handOver(reply, selected: selected, excluded: excluded, conversation: saveChat) }
            } label: {
                Text("Hand off to \(destination)").font(.body.weight(.semibold)).frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent).controlSize(.large)
            .accessibilityIdentifier("task-continue")
            .accessibilityHint("Confirms all writers and operations are stopped. Shares context and allows editing and new source files.")
            .disabled(!ready)
        }.multilineTextAlignment(.center)
    }
}

private struct ProviderMark: View {
    let claude: Bool
    let capacity: Double?
    var size: CGFloat = 66

    var body: some View {
        let ink = claude ? Color(red: 1, green: 0.57, blue: 0.39) : Color(red: 0.37, green: 0.75, blue: 1)
        ZStack {
            Circle().fill(ink.opacity(0.14)).padding(5)
            if let capacity {
                Circle().stroke(ink.opacity(0.2), lineWidth: 3)
                Circle().trim(from: 0, to: capacity / 100)
                    .stroke(ink, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            if claude {
                ForEach(0..<12, id: \.self) { i in
                    Capsule().fill(ink).frame(width: 3.8, height: i.isMultiple(of: 3) ? 19 : 15)
                        .offset(y: -8).rotationEffect(.degrees(Double(i) * 30 + 10))
                }
            } else {
                Image(systemName: "terminal.fill").font(.system(size: 28)).foregroundStyle(ink)
            }
        }.frame(width: 66, height: 66).accessibilityHidden(true)
            .scaleEffect(size / 66).frame(width: size, height: size)
    }
}

/// Capacity rings show measured allowance. No animation implies an estimated percent complete.
private struct OfferRow: View {
    let item: Work
    let offer: CapacityOffer

    var body: some View {
        let claude = item.provider == .claude
        HStack(spacing: 12) {
            ProviderMark(claude: claude, capacity: offer.remaining, size: 42)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: item.title).font(.headline)
                Text("Handoff available").font(.subheadline.weight(.semibold)).foregroundStyle(Tint.amber)
                Text("\(offer.remaining.formatted())% → \(claude ? "Codex" : "Claude") \(offer.alternate.formatted())%")
                    .font(.subheadline).foregroundStyle(.secondary)
                if let reset = offer.reset {
                    Text("Resets in \(Date(timeIntervalSince1970: reset), style: .relative)")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.secondary)
        }.contentShape(.rect)
    }
}

private struct TransferRoute: View {
    let row: Work
    let offer: CapacityOffer?
    let busy: Bool
    let arrived: Bool
    @Environment(\.accessibilityReduceMotion) private var quiet

    var body: some View {
        let source = row.provider == .claude
        HStack(alignment: .top, spacing: 6) {
            endpoint(claude: source, capacity: offer?.remaining)
                .opacity(arrived ? 0.5 : 1)
            ZStack {
                Capsule().fill(.secondary.opacity(0.24)).frame(height: 2)
                Group {
                    if arrived {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    } else if busy {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.right").foregroundStyle(.primary)
                    }
                }
                .font(.headline).frame(width: 34, height: 34).background(.regularMaterial, in: Circle())
            }.frame(width: 76, height: 66).accessibilityHidden(true)
            endpoint(claude: !source, capacity: offer?.alternate)
                .scaleEffect(arrived && !quiet ? 1.08 : 1)
        }
        .animation(quiet ? nil : .snappy(duration: 0.32), value: arrived)
    }

    private func endpoint(claude: Bool, capacity: Double?) -> some View {
        let name = claude ? "Claude" : "Codex"
        return VStack(spacing: 7) {
            ProviderMark(claude: claude, capacity: capacity)
            Text(name).font(.subheadline.weight(.semibold))
            if let capacity {
                Text("\(capacity.formatted())% left").font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
        }.frame(minWidth: 82).accessibilityElement(children: .combine)
    }
}

private struct CapacityLine: View {
    let row: Work
    let offer: CapacityOffer

    var body: some View {
        let claude = row.provider == .claude
        let from = claude ? "Claude" : "Codex"
        let to = claude ? "Codex" : "Claude"
        VStack(alignment: .leading, spacing: 2) {
            Text("\(from) \(offer.remaining.formatted())% left · \(to) \(offer.alternate.formatted())% left")
            if let reset = offer.reset {
                Text("Resets \(Date(timeIntervalSince1970: reset).formatted(date: .abbreviated, time: .shortened))")
            }
        }.font(.subheadline).foregroundStyle(.secondary)
    }
}

private struct ConversationList: View {
    let model: Model
    var body: some View {
        List {
            if let list = model.conversationList {
                if list.isEmpty { Text("No handoff conversations from the last seven days.") }
                ForEach(list) { entry in
                    NavigationLink {
                        Dialogue(model: model, initial: entry)
                    } label: {
                        VStack(alignment: .leading) {
                            Text(verbatim: entry.project).font(.headline)
                            Text("\(entry.agent) · \(Date(timeIntervalSince1970: entry.updated).formatted())")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
            } else if let problem = model.chatMessage {
                Text(verbatim: problem)
                Button("Retry") { model.conversations() }
            } else { ProgressView("Asking your Mac…") }
        }
        .navigationTitle("Handoff conversations").navigationBarTitleDisplayMode(.inline)
        .onAppear { if model.isolatedPending == nil { model.conversations() } }
        .onChange(of: model.isolatedPending?.id) { _, id in
            if id == nil && model.conversationList == nil && model.chatMessage == nil && model.dialogue == nil {
                model.conversations()
            }
        }
    }
}

private struct Dialogue: View {
    let model: Model
    let initial: ConversationInfo
    @State private var message = ""
    @State private var sentRevision: UUID?

    private var chat: SuccessorChat? {
        guard let value = model.dialogue, value.info.id == initial.id else { return nil }
        return value
    }

    var body: some View {
        ScrollViewReader { proxy in
            List {
                if let chat {
                    Section {
                        Text(verbatim: chat.info.destination)
                        Text("This conversation stays in Underway. Replies use the approved context and messages, without file access. Extra usage may apply.")
                    }
                    ForEach(chat.messages.indices, id: \.self) { i in
                        Section(i == 0 ? "Approved context" : (i.isMultiple(of: 2) ? "You" : initial.agent)) {
                            Text(verbatim: chat.messages[i]).textSelection(.enabled)
                        }.id(i)
                    }
                    if chat.pending {
                        Text("Your Mac could not confirm the last reply. Keep the confirmed conversation without resending anything.")
                        Button("Continue from last confirmed reply") { model.conversations(chat.info, recover: true) }
                            .disabled(model.isolatedPending != nil)
                    }
                }
                if model.isolatedPending != nil { ProgressView("Waiting for your Mac…") }
                if let problem = model.chatMessage {
                    Text(verbatim: problem)
                    Button("Reload conversation") { model.conversations(initial) }
                }
            }
            .onChange(of: chat?.info.revision, initial: true) { _, revision in
                if let chat {
                    if let sentRevision, revision != sentRevision { message = ""; self.sentRevision = nil }
                    proxy.scrollTo(chat.messages.count - 1, anchor: .bottom)
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if let chat, !chat.pending, model.chatMessage == nil {
                HStack(alignment: .bottom) {
                    TextField("Message \(initial.agent)", text: $message, axis: .vertical)
                        .lineLimit(1...5).textFieldStyle(.roundedBorder).accessibilityIdentifier("chat-note")
                        .disabled(model.isolatedPending != nil)
                    Button {
                        sentRevision = chat.info.revision
                        model.conversations(chat.info, sending: message)
                    } label: {
                        Image(systemName: "arrow.up.circle.fill").font(.title).frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Send message")
                    .disabled(model.isolatedPending != nil || message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || message.utf8.count > 1800)
                }.padding(.horizontal).padding(.vertical, 6).background(.bar)
            }
        }
        .navigationTitle(initial.agent + " · " + (chat?.info.project ?? initial.project)).navigationBarTitleDisplayMode(.inline)
        .onAppear { if chat == nil { model.conversations(initial) } }
    }
}
