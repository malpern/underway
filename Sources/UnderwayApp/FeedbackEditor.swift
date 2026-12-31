import SwiftUI
import AVFoundation
#if os(macOS)
import UnderwayCore
#endif

struct FeedbackInk: View {
    let mark: FeedbackMark
    var body: some View {
        Canvas { context, size in
            let unit = max(2, min(size.width, size.height) / 110)
            let rect = CGRect(x: mark.x * size.width, y: mark.y * size.height,
                              width: mark.width * size.width, height: mark.height * size.height)
            let path = rect.isEmpty ? Path(ellipseIn: rect.insetBy(dx: -4 * unit, dy: -4 * unit)) : Path(rect)
            context.stroke(path, with: .color(.black.opacity(0.8)), lineWidth: unit * 2.7)
            context.stroke(path, with: .color(.white), lineWidth: unit * 2)
            context.stroke(path, with: .color(.orange), lineWidth: unit * 1.3)
        }.allowsHitTesting(false)
    }
}

@MainActor @Observable private final class VoiceNote {
    var audio: Data?
    var recording = false
    var playing = false
    var seconds = 0
    var problem: String?
    var requesting = false
    private var recorder: AVAudioRecorder?
    private var player: AVAudioPlayer?
    private var timer: Task<Void, Never>?
    private var active = false

    func record() async {
        requesting = true
        defer { requesting = false }
        problem = nil
        guard await AVCaptureDevice.requestAccess(for: .audio) else {
            problem = "Allow microphone access in Settings to record a note."
            return
        }
        guard requesting, !Task.isCancelled else { return }
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".m4a")
        do {
            #if os(iOS)
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, options: [.defaultToSpeaker])
            try session.setActive(true)
            active = true
            #endif
            let input = try AVAudioRecorder(url: url, settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 16000,
                AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 32000])
            recorder = input
            guard input.record(forDuration: 60) else { throw CocoaError(.fileWriteUnknown) }
            recording = true
            seconds = 0
            monitor()
        } catch {
            stop(discard: true)
            try? FileManager.default.removeItem(at: url)
            problem = "Couldn’t start recording. Try again or type a note."
        }
    }

    func play() {
        guard let audio else { return }
        do {
            #if os(iOS)
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback)
            try session.setActive(true)
            active = true
            #endif
            player = try AVAudioPlayer(data: audio)
            guard player?.play() == true else { throw CocoaError(.fileReadUnknown) }
            playing = true
            monitor()
        } catch { stop(); problem = "Couldn’t play this note." }
    }

    private func monitor() {
        timer = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200))
                guard !Task.isCancelled, let self else { return }
                if let recorder { seconds = Int(recorder.currentTime) }
                if recorder?.isRecording != true && player?.isPlaying != true { stop(); return }
            }
        }
    }

    func stop(discard: Bool = false) {
        requesting = false
        timer?.cancel()
        player?.stop()
        player = nil
        playing = false
        if let recorder {
            recorder.stop()
            if !discard {
                if let data = try? Data(contentsOf: recorder.url), (1...384000).contains(data.count),
                   let length = try? AVAudioPlayer(data: data).duration, length > 0 {
                    audio = data
                    seconds = Int(ceil(length))
                } else { problem = "Recording unavailable. Try again or type a note." }
            }
            try? FileManager.default.removeItem(at: recorder.url)
            self.recorder = nil
        }
        recording = false
        #if os(iOS)
        if active { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
        #endif
        active = false
    }
}

struct FeedbackEditor: View {
    let item: Image
    let target: String
    let submit: (FeedbackMark?, String, Data?) -> Bool
    let cancel: () -> Void
    @State private var voice = VoiceNote()
    @State private var note = ""
    @State private var mark: FeedbackMark?
    @State private var sending = false
    @Environment(\.scenePhase) private var phase
    @FocusState private var writing: Bool

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Button("Cancel", action: cancel)
                Spacer()
                Button("Send to \(target)") {
                    guard !sending else { return }
                    sending = true
                    voice.stop()
                    if !submit(mark, note, voice.audio) {
                        sending = false
                        voice.problem = "Couldn’t save feedback. Try again."
                    }
                }.buttonStyle(.borderedProminent)
                    .disabled(sending || voice.recording || voice.requesting || note.utf8.count > 4000 ||
                        (voice.audio == nil && note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
            }
            item.resizable().scaledToFit()
                .overlay {
                    GeometryReader { geo in
                        Color.clear.contentShape(Rectangle()).gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                            let size = geo.size
                            guard size.width > 0, size.height > 0 else { return }
                            func bound(_ n: CGFloat) -> Double { min(1, max(0, n)) }
                            let start = drag.startLocation, end = drag.location
                            let x = bound(start.x / size.width), y = bound(start.y / size.height)
                            let u = bound(end.x / size.width), v = bound(end.y / size.height)
                            if abs(start.x - end.x) < 5 || abs(start.y - end.y) < 5 {
                                mark = FeedbackMark(x: x, y: y, width: 0, height: 0)
                            } else {
                                mark = FeedbackMark(x: min(x,u), y: min(y,v), width: abs(x-u), height: abs(y-v))
                            }
                        }.onEnded { _ in writing = false })
                    }
                    if let mark { FeedbackInk(mark: mark) }
                }
                .accessibilityLabel("Mark screenshot")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack {
                Text("Tap a spot or drag a rectangle").foregroundStyle(.secondary)
                Spacer()
                if mark != nil { Button("Clear mark") { mark = nil } }
            }.font(.callout)
            TextField("Add a note", text: $note).textFieldStyle(.roundedBorder).focused($writing)
                .onSubmit { writing = false }
            HStack {
                if voice.recording {
                    Button { voice.stop() } label: { Label("Stop", systemImage: "stop.circle.fill") }.tint(.red)
                    Text("\(voice.seconds) / 60s").monospacedDigit()
                } else if voice.audio != nil {
                    Button { voice.playing ? voice.stop() : voice.play() } label: {
                        Label(voice.playing ? "Stop" : "Play \(voice.seconds)s", systemImage: voice.playing ? "stop.fill" : "play.fill")
                    }
                    Spacer()
                    Button("Remove audio") { voice.stop(); voice.audio = nil; voice.problem = nil }
                } else {
                    Button { writing = false; Task { await voice.record() } } label: {
                        Label("Record voice note", systemImage: "mic")
                    }.disabled(voice.requesting)
                    Spacer()
                }
            }.buttonStyle(.bordered)
            if note.utf8.count > 4000 { Text("Shorten your note to send it.").font(.callout) }
            else if let error = voice.problem { Text(error).font(.callout) }
        }.padding()
        #if os(iOS)
        .toolbar(.hidden, for: .navigationBar)
        .interactiveDismissDisabled(voice.recording || voice.audio != nil || !note.isEmpty)
        #endif
        .onDisappear { voice.stop(discard: true) }
        .onChange(of: phase) { if phase == .background { voice.stop() } }
    }
}
