import AppKit
import CoreAudio
import Foundation

struct AudioDeviceInfo: Identifiable, Equatable {
    let id: AudioDeviceID
    let name: String
    let uid: String
    let outputStreams: [AudioStreamInfo]
}

struct AudioStreamInfo: Equatable {
    let index: Int
    let streamID: AudioStreamID
    let name: String
    let channelCount: Int
    let sampleRate: Double
}

struct CaptureTarget: Equatable {
    var djayRunning: Bool
    var djayProcessIDs: [AudioObjectID]
    var flx10: AudioDeviceInfo?
    var outputDevice: AudioDeviceInfo?
    var masterStreamIndex: Int?
    var summary: String
}

enum DjaySession {
    static let bundleID = "com.algoriddim.djay-iphone-free"

    static func currentTarget() -> CaptureTarget {
        let processes = djayProcessIDs()
        let devices = allDevices()
        let flx10 = devices.first(where: isFLX10)
        let djayOutputs = processes.flatMap { processOutputDevices($0) }
        let outputDevice = flx10
            ?? devices.first(where: { djayOutputs.contains($0.id) })
            ?? devices.first(where: { $0.uid == defaultOutputUID() })

        let masterStream = masterStreamIndex(on: outputDevice)
        let summary: String
        if processes.isEmpty {
            summary = "Open djay Pro 6 to capture the master."
        } else if let flx10 {
            let streamText = masterStream.map { "stream \($0 + 1)" } ?? "master"
            summary = "Capturing djay master from \(flx10.name) (\(streamText), channels 1–2)."
        } else if let outputDevice {
            summary = "FLX10 not connected. Capturing djay master from \(outputDevice.name)."
        } else {
            summary = "djay Pro is open, but no output device was found."
        }

        return CaptureTarget(
            djayRunning: !processes.isEmpty,
            djayProcessIDs: processes,
            flx10: flx10,
            outputDevice: outputDevice,
            masterStreamIndex: masterStream,
            summary: summary
        )
    }

    static func djayProcessIDs() -> [AudioObjectID] {
        let processIDs = CoreAudioHelpers.getIDList(CoreAudioHelpers.systemObject, kAudioHardwarePropertyProcessObjectList)
        let runningApps = NSWorkspace.shared.runningApplications
        var matches: [AudioObjectID] = []

        for processID in processIDs {
            let bundle = CoreAudioHelpers.getString(processID, kAudioProcessPropertyBundleID) ?? ""
            if bundle == bundleID || bundle.localizedCaseInsensitiveContains("djay") {
                matches.append(processID)
                continue
            }

            var pidAddress = CoreAudioHelpers.propertyAddress(kAudioProcessPropertyPID)
            var pid: pid_t = 0
            var size = UInt32(MemoryLayout<pid_t>.size)
            if AudioObjectGetPropertyData(processID, &pidAddress, 0, nil, &size, &pid) == noErr,
               let app = runningApps.first(where: { $0.processIdentifier == pid }),
               (app.bundleIdentifier == bundleID || (app.localizedName ?? "").localizedCaseInsensitiveContains("djay")) {
                matches.append(processID)
            }
        }
        return matches
    }

    static func allDevices() -> [AudioDeviceInfo] {
        CoreAudioHelpers.getIDList(CoreAudioHelpers.systemObject, kAudioHardwarePropertyDevices).compactMap(deviceInfo)
    }

    static func deviceInfo(_ id: AudioDeviceID) -> AudioDeviceInfo? {
        guard let name = CoreAudioHelpers.getString(id, kAudioObjectPropertyName),
              let uid = CoreAudioHelpers.getString(id, kAudioDevicePropertyDeviceUID) else { return nil }
        let streams = CoreAudioHelpers.getIDList(id, kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeOutput)
        let infos: [AudioStreamInfo] = streams.enumerated().compactMap { index, streamID in
            guard let format = CoreAudioHelpers.streamFormat(streamID) else { return nil }
            return AudioStreamInfo(
                index: index,
                streamID: streamID,
                name: CoreAudioHelpers.getString(streamID, kAudioObjectPropertyName) ?? "Stream \(index + 1)",
                channelCount: Int(format.mChannelsPerFrame),
                sampleRate: format.mSampleRate
            )
        }
        return AudioDeviceInfo(id: id, name: name, uid: uid, outputStreams: infos)
    }

    static func isFLX10(_ device: AudioDeviceInfo) -> Bool {
        let haystack = "\(device.name) \(device.uid)".lowercased()
        return haystack.contains("flx10") || haystack.contains("flx-10") || haystack.contains("ddj-flx10")
    }

    static func masterStreamIndex(on device: AudioDeviceInfo?) -> Int? {
        guard let device, !device.outputStreams.isEmpty else { return nil }
        if let named = device.outputStreams.first(where: { $0.name.localizedCaseInsensitiveContains("master") }) {
            return named.index
        }
        if isFLX10(device) {
            return device.outputStreams.first?.index
        }
        return device.outputStreams.first?.index
    }

    private static func processOutputDevices(_ processID: AudioObjectID) -> [AudioDeviceID] {
        CoreAudioHelpers.getIDList(processID, kAudioProcessPropertyDevices, scope: kAudioObjectPropertyScopeOutput)
    }

    private static func defaultOutputUID() -> String? {
        var address = CoreAudioHelpers.propertyAddress(kAudioHardwarePropertyDefaultOutputDevice)
        var deviceID = AudioDeviceID()
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(CoreAudioHelpers.systemObject, &address, 0, nil, &size, &deviceID)
        guard status == noErr else { return nil }
        return CoreAudioHelpers.getString(deviceID, kAudioDevicePropertyDeviceUID)
    }
}
