import CoreAudio
import Foundation

final class MasterTapCapture: @unchecked Sendable {
    var onLevels: ((Float, Float) -> Void)?
    var onError: ((String) -> Void)?

    private let controlQueue = DispatchQueue(label: "djay-recorder.capture.control")
    private let writerQueue = DispatchQueue(label: "djay-recorder.capture.writer")
    private let ring = StereoRingBuffer(capacityFrames: 48_000 * 4)

    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var ioProcID: AudioDeviceIOProcID?
    private var drainTimer: DispatchSourceTimer?
    private var writer: WavWriter?
    private var recordingURL: URL?
    private var sampleRate: Double = 48_000
    private var isRunning = false
    private var peakLeft: Float = 0
    private var peakRight: Float = 0
    private var silentCallbacks = 0
    private var heardAudio = false

    var currentSampleRate: Double { sampleRate }

    func startMonitoring(target: CaptureTarget) throws {
        try controlQueue.sync {
            try stopLocked()
            try startLocked(target: target)
        }
    }

    func startRecording(to url: URL) throws {
        try writerQueue.sync {
            writer = try WavWriter(url: url, sampleRate: sampleRate)
            recordingURL = url
        }
    }

    func stopRecording() throws -> URL? {
        try writerQueue.sync {
            drainRingLocked()
            try writer?.finish()
            writer = nil
            let url = recordingURL
            recordingURL = nil
            return url
        }
    }

    func stop() {
        controlQueue.sync {
            try? stopLocked()
        }
    }

    private func startLocked(target: CaptureTarget) throws {
        guard !target.djayProcessIDs.isEmpty else {
            throw CoreAudioError.message("djay Pro is not running.")
        }

        let description = makeTapDescription(target: target)
        description.name = "djay master tap"
        description.uuid = UUID()
        description.isPrivate = true
        description.muteBehavior = .unmuted

        try CoreAudioHelpers.check("Create process tap", AudioHardwareCreateProcessTap(description, &tapID))

        if let format = CoreAudioHelpers.tapFormat(tapID), format.mSampleRate > 0 {
            sampleRate = format.mSampleRate
        } else if let deviceRate = target.outputDevice?.outputStreams.first?.sampleRate, deviceRate > 0 {
            sampleRate = deviceRate
        }

        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "djay Recorder Tap",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapAutoStartKey: false,
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapUIDKey: description.uuid.uuidString,
                kAudioSubTapDriftCompensationKey: true
            ]]
        ]

        try CoreAudioHelpers.check(
            "Create aggregate device",
            AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &aggregateID)
        )

        if let aggregateRate = CoreAudioHelpers.getFloat64(aggregateID, kAudioDevicePropertyNominalSampleRate), aggregateRate > 0 {
            sampleRate = aggregateRate
        }

        var createdProc: AudioDeviceIOProcID?
        try CoreAudioHelpers.check(
            "Create IO proc",
            AudioDeviceCreateIOProcIDWithBlock(&createdProc, aggregateID, nil) { [weak self] _, inputData, _, _, _ in
                self?.handleInput(inputData)
            }
        )
        ioProcID = createdProc
        try CoreAudioHelpers.check("Start capture", AudioDeviceStart(aggregateID, ioProcID))
        isRunning = true
        heardAudio = false
        silentCallbacks = 0
        startDrainTimer()
    }

    private func stopLocked() throws {
        drainTimer?.cancel()
        drainTimer = nil
        writerQueue.sync {
            drainRingLocked()
            try? writer?.finish()
            writer = nil
            recordingURL = nil
        }

        if aggregateID != kAudioObjectUnknown {
            if let ioProcID {
                AudioDeviceStop(aggregateID, ioProcID)
                AudioDeviceDestroyIOProcID(aggregateID, ioProcID)
            }
            AudioHardwareDestroyAggregateDevice(aggregateID)
        }
        if tapID != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tapID)
        }
        ioProcID = nil
        aggregateID = AudioObjectID(kAudioObjectUnknown)
        tapID = AudioObjectID(kAudioObjectUnknown)
        isRunning = false
    }

    private func makeTapDescription(target: CaptureTarget) -> CATapDescription {
        let processIDs = target.djayProcessIDs
        if let device = target.outputDevice, let stream = target.masterStreamIndex {
            let description = CATapDescription(processes: processIDs, deviceUID: device.uid, stream: UInt(stream))
            description.isMixdown = false
            return description
        }
        return CATapDescription(stereoMixdownOfProcesses: processIDs)
    }

    private func handleInput(_ inputData: UnsafePointer<AudioBufferList>) {
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inputData))
        guard !buffers.isEmpty else { return }

        var localPeakL: Float = 0
        var localPeakR: Float = 0

        if buffers.count == 1, let data = buffers[0].mData {
            let channels = Int(buffers[0].mNumberChannels)
            let frames = Int(buffers[0].mDataByteSize) / (MemoryLayout<Float>.size * max(channels, 1))
            let samples = data.assumingMemoryBound(to: Float.self)
            ring.writeInterleavedMaster(samples, frames: frames, channels: channels)
            for frame in 0..<frames {
                let left = abs(samples[frame * max(channels, 1)])
                let right = channels > 1 ? abs(samples[frame * max(channels, 1) + 1]) : left
                localPeakL = max(localPeakL, left)
                localPeakR = max(localPeakR, right)
            }
        } else {
            let leftBuffer = buffers[0]
            let rightBuffer = buffers.count > 1 ? buffers[1] : buffers[0]
            guard let leftData = leftBuffer.mData else { return }
            let left = leftData.assumingMemoryBound(to: Float.self)
            let right = rightBuffer.mData?.assumingMemoryBound(to: Float.self)
            let frames = Int(leftBuffer.mDataByteSize) / MemoryLayout<Float>.size
            ring.write(left: left, right: right, frames: frames, stride: 1)
            for frame in 0..<frames {
                localPeakL = max(localPeakL, abs(left[frame]))
                localPeakR = max(localPeakR, abs((right ?? left)[frame]))
            }
        }

        peakLeft = max(peakLeft * 0.85, localPeakL)
        peakRight = max(peakRight * 0.85, localPeakR)
        if localPeakL > 0.000_01 || localPeakR > 0.000_01 {
            heardAudio = true
            silentCallbacks = 0
        } else {
            silentCallbacks += 1
        }
        onLevels?(peakLeft, peakRight)
    }

    private func startDrainTimer() {
        let timer = DispatchSource.makeTimerSource(queue: writerQueue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(15))
        timer.setEventHandler { [weak self] in
            self?.drainRingLocked()
        }
        timer.resume()
        drainTimer = timer
    }

    private func drainRingLocked() {
        var chunk = [Float](repeating: 0, count: 2048 * 2)
        while true {
            let frames = chunk.withUnsafeMutableBufferPointer { pointer in
                ring.read(into: pointer.baseAddress!, maxFrames: 2048)
            }
            if frames == 0 { break }
            do {
                try chunk.withUnsafeBufferPointer { pointer in
                    try writer?.writeInterleaved(pointer.baseAddress!, frames: frames)
                }
            } catch {
                onError?(error.localizedDescription)
                break
            }
        }
    }
}
