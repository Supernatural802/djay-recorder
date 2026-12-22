import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var controller: RecorderController

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            header
            statusCard
            meters
            controls
            recordings
        }
        .padding(22)
        .frame(minWidth: 520, minHeight: 640)
        .background(Color(red: 0.07, green: 0.07, blue: 0.08))
        .preferredColorScheme(.dark)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("djay Recorder")
                .font(.system(size: 28, weight: .semibold))
            Text("Master output only · FLX10 channels 1–2")
                .foregroundStyle(.secondary)
        }
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Circle()
                    .fill(controller.isRecording ? Color.red : (controller.target.djayRunning ? Color.green : Color.orange))
                    .frame(width: 10, height: 10)
                Text(controller.status)
                    .font(.headline)
                Spacer()
                Text(timeString(controller.elapsed))
                    .font(.system(.title3, design: .monospaced))
                    .opacity(controller.isRecording ? 1 : 0.45)
            }
            Text(controller.detail)
                .foregroundStyle(.secondary)
            if controller.target.flx10 == nil {
                Text("Connect the DDJ-FLX10 so the recorder can lock onto master channels 1–2 and leave headphone cue out of the file.")
                    .font(.callout)
                    .foregroundStyle(.yellow)
            }
            if let error = controller.errorMessage {
                Text(error)
                    .font(.callout)
                    .foregroundStyle(.red)
            }
        }
        .padding(14)
        .background(Color.white.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var meters: some View {
        VStack(alignment: .leading, spacing: 8) {
            meterRow(label: "L", value: controller.leftLevel)
            meterRow(label: "R", value: controller.rightLevel)
        }
    }

    private func meterRow(label: String, value: Float) -> some View {
        HStack {
            Text(label)
                .font(.system(.body, design: .monospaced))
                .frame(width: 16)
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.08))
                    Capsule()
                        .fill(meterColor(value))
                        .frame(width: max(6, proxy.size.width * CGFloat(min(value, 1))))
                }
            }
            .frame(height: 12)
        }
    }

    private var controls: some View {
        HStack(spacing: 12) {
            Picker("Format", selection: $controller.format) {
                ForEach(RecordingFormat.allCases) { format in
                    Text(format.title).tag(format)
                }
            }
            .pickerStyle(.segmented)
            .disabled(controller.isRecording || controller.isBusy)
            .frame(width: 220)

            Spacer()

            Button(controller.isRecording ? "Stop" : "Record") {
                controller.toggleRecording()
            }
            .keyboardShortcut(.space, modifiers: [])
            .buttonStyle(.borderedProminent)
            .tint(controller.isRecording ? .red : .accentColor)
            .disabled(controller.isBusy || (!controller.target.djayRunning && !controller.isRecording))
        }
    }

    private var recordings: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Recordings")
                    .font(.headline)
                Spacer()
                Button("Open Folder") {
                    controller.revealRecordingsFolder()
                }
            }
            if controller.recordings.isEmpty {
                Text("Saved mixes will show up here.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                List(controller.recordings) { item in
                    HStack {
                        Text(item.name)
                        Spacer()
                        Button("Show") {
                            controller.reveal(item)
                        }
                    }
                }
                .listStyle(.inset)
            }
        }
    }

    private func meterColor(_ value: Float) -> Color {
        if value > 0.9 { return .red }
        if value > 0.7 { return .yellow }
        return .green
    }

    private func timeString(_ interval: TimeInterval) -> String {
        let total = Int(interval)
        return String(format: "%02d:%02d:%02d", total / 3600, (total % 3600) / 60, total % 60)
    }
}
