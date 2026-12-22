import AppKit
import Combine
import Foundation

struct RecordingItem: Identifiable, Equatable {
    let id: URL
    let name: String
    let date: Date
}

@MainActor
final class RecorderController: ObservableObject {
    @Published var format: RecordingFormat = .wav
    @Published var isRecording = false
    @Published var isBusy = false
    @Published var elapsed: TimeInterval = 0
    @Published var leftLevel: Float = 0
    @Published var rightLevel: Float = 0
    @Published var status = "Starting…"
    @Published var detail = ""
    @Published var errorMessage: String?
    @Published var recordings: [RecordingItem] = []
    @Published var target = DjaySession.currentTarget()

    let recordingsDirectory: URL = {
        let music = FileManager.default.urls(for: .musicDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Music")
        return music.appendingPathComponent("djay Recorder", isDirectory: true)
    }()

    private let capture = MasterTapCapture()
    private var monitorTimer: Timer?
    private var elapsedTimer: Timer?
    private var startedAt: Date?
    private var currentWavURL: URL?

    init() {
        capture.onLevels = { [weak self] left, right in
            DispatchQueue.main.async {
                self?.leftLevel = left
                self?.rightLevel = right
            }
        }
        capture.onError = { [weak self] message in
            DispatchQueue.main.async {
                self?.errorMessage = message
            }
        }
        try? FileManager.default.createDirectory(at: recordingsDirectory, withIntermediateDirectories: true)
        refreshRecordings()
        startMonitoring()
        monitorTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refreshTargetIfNeeded()
            }
        }
    }

    deinit {
        monitorTimer?.invalidate()
        elapsedTimer?.invalidate()
        capture.stop()
    }

    func toggleRecording() {
        if isRecording {
            stopRecording()
        } else {
            startRecording()
        }
    }

    func revealRecordingsFolder() {
        NSWorkspace.shared.open(recordingsDirectory)
    }

    func reveal(_ item: RecordingItem) {
        NSWorkspace.shared.activateFileViewerSelecting([item.id])
    }

    func refreshTargetIfNeeded() {
        let latest = DjaySession.currentTarget()
        let deviceChanged = latest.outputDevice?.uid != target.outputDevice?.uid
        let processChanged = latest.djayProcessIDs != target.djayProcessIDs
        target = latest
        detail = latest.summary
        if !isRecording && (deviceChanged || processChanged) {
            startMonitoring()
        } else if latest.djayRunning {
            status = isRecording ? "Recording master" : "Ready"
        } else {
            status = "Waiting for djay Pro"
        }
    }

    private func startMonitoring() {
        target = DjaySession.currentTarget()
        detail = target.summary
        guard target.djayRunning else {
            capture.stop()
            status = "Waiting for djay Pro"
            leftLevel = 0
            rightLevel = 0
            return
        }

        status = "Connecting to djay master…"
        let snapshot = target
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            do {
                try self.capture.startMonitoring(target: snapshot)
                DispatchQueue.main.async {
                    self.status = "Ready"
                    self.errorMessage = nil
                }
            } catch {
                DispatchQueue.main.async {
                    self.status = "Could not start capture"
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func startRecording() {
        errorMessage = nil
        guard target.djayRunning else {
            errorMessage = "Open djay Pro 6 first."
            return
        }
        if format == .mp3 && Mp3Encoder.lamePath == nil {
            errorMessage = "MP3 needs LAME. Install it with brew install lame."
            return
        }

        isBusy = true
        let stamp = Self.timestamp()
        let wavURL = recordingsDirectory.appendingPathComponent("djay-master-\(stamp).wav")
        currentWavURL = wavURL
        let snapshot = DjaySession.currentTarget()

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            do {
                if !snapshot.djayRunning {
                    throw CoreAudioError.message("djay Pro is not running.")
                }
                try self.capture.startMonitoring(target: snapshot)
                try self.capture.startRecording(to: wavURL)
                DispatchQueue.main.async {
                    self.isBusy = false
                    self.isRecording = true
                    self.startedAt = Date()
                    self.elapsed = 0
                    self.status = "Recording master"
                    self.startElapsedTimer()
                }
            } catch {
                DispatchQueue.main.async {
                    self.isBusy = false
                    self.errorMessage = error.localizedDescription
                    self.status = "Could not start recording"
                }
            }
        }
    }

    private func stopRecording() {
        isBusy = true
        elapsedTimer?.invalidate()
        elapsedTimer = nil
        let chosenFormat = format
        let wavURL = currentWavURL

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            do {
                let finishedWav = try self.capture.stopRecording() ?? wavURL
                var finalURL = finishedWav
                if chosenFormat == .mp3, let finishedWav {
                    let mp3URL = finishedWav.deletingPathExtension().appendingPathExtension("mp3")
                    try Mp3Encoder.encode(wavURL: finishedWav, mp3URL: mp3URL)
                    try? FileManager.default.removeItem(at: finishedWav)
                    finalURL = mp3URL
                }
                DispatchQueue.main.async {
                    self.isBusy = false
                    self.isRecording = false
                    self.status = "Saved \(finalURL?.lastPathComponent ?? "recording")"
                    self.currentWavURL = nil
                    self.refreshRecordings()
                    self.startMonitoring()
                }
            } catch {
                DispatchQueue.main.async {
                    self.isBusy = false
                    self.isRecording = false
                    self.errorMessage = error.localizedDescription
                    self.status = "Could not finish recording"
                    self.refreshRecordings()
                }
            }
        }
    }

    private func startElapsedTimer() {
        elapsedTimer?.invalidate()
        elapsedTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let startedAt = self.startedAt else { return }
                self.elapsed = Date().timeIntervalSince(startedAt)
            }
        }
    }

    private func refreshRecordings() {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: recordingsDirectory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        recordings = files
            .filter { ["wav", "mp3"].contains($0.pathExtension.lowercased()) }
            .compactMap { url in
                let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date.distantPast
                return RecordingItem(id: url, name: url.lastPathComponent, date: date)
            }
            .sorted { $0.date > $1.date }
    }

    private static func timestamp() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        return formatter.string(from: Date())
    }
}
