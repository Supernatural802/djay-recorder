import Foundation

enum RecordingFormat: String, CaseIterable, Identifiable {
    case wav
    case mp3

    var id: String { rawValue }

    var title: String {
        switch self {
        case .wav: return "WAV"
        case .mp3: return "MP3 320"
        }
    }

    var fileExtension: String { rawValue }
}

final class WavWriter {
    private let handle: FileHandle
    private let sampleRate: Int
    private var dataByteCount: UInt32 = 0
    private var scratch = [UInt8](repeating: 0, count: 4096 * 6)

    init(url: URL, sampleRate: Double) throws {
        self.sampleRate = Int(sampleRate.rounded())
        FileManager.default.createFile(atPath: url.path, contents: nil)
        handle = try FileHandle(forWritingTo: url)
        try handle.write(contentsOf: Self.header(sampleRate: self.sampleRate, dataByteCount: 0))
    }

    func writeInterleaved(_ samples: UnsafePointer<Float>, frames: Int) throws {
        let byteCount = frames * 6
        if scratch.count < byteCount {
            scratch = [UInt8](repeating: 0, count: byteCount)
        }
        scratch.withUnsafeMutableBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            for frame in 0..<frames {
                write24(samples[frame * 2], into: bytes.baseAddress! + frame * 6)
                write24(samples[frame * 2 + 1], into: bytes.baseAddress! + frame * 6 + 3)
            }
        }
        try scratch.withUnsafeBytes { raw in
            try handle.write(contentsOf: Data(bytes: raw.baseAddress!, count: byteCount))
        }
        dataByteCount += UInt32(byteCount)
    }

    func finish() throws {
        try handle.seek(toOffset: 0)
        try handle.write(contentsOf: Self.header(sampleRate: sampleRate, dataByteCount: dataByteCount))
        try handle.close()
    }

    private func write24(_ sample: Float, into pointer: UnsafeMutablePointer<UInt8>) {
        let clipped = max(-1.0, min(1.0, sample))
        let value = Int32((clipped * 8_388_607.0).rounded())
        pointer[0] = UInt8(truncatingIfNeeded: value)
        pointer[1] = UInt8(truncatingIfNeeded: value >> 8)
        pointer[2] = UInt8(truncatingIfNeeded: value >> 16)
    }

    private static func header(sampleRate: Int, dataByteCount: UInt32) -> Data {
        var data = Data()
        func append(_ string: String) { data.append(contentsOf: string.utf8) }
        func append16(_ value: UInt16) {
            var value = value.littleEndian
            data.append(Data(bytes: &value, count: 2))
        }
        func append32(_ value: UInt32) {
            var value = value.littleEndian
            data.append(Data(bytes: &value, count: 4))
        }

        let channels: UInt16 = 2
        let bits: UInt16 = 24
        let blockAlign = channels * bits / 8
        let byteRate = UInt32(sampleRate) * UInt32(blockAlign)

        append("RIFF")
        append32(36 + dataByteCount)
        append("WAVE")
        append("fmt ")
        append32(16)
        append16(1)
        append16(channels)
        append32(UInt32(sampleRate))
        append32(byteRate)
        append16(blockAlign)
        append16(bits)
        append("data")
        append32(dataByteCount)
        return data
    }
}

enum Mp3Encoder {
    static var lamePath: String? {
        let candidates = [
            "/opt/homebrew/bin/lame",
            "/usr/local/bin/lame"
        ]
        return candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) })
    }

    static func encode(wavURL: URL, mp3URL: URL) throws {
        guard let lamePath else {
            throw CoreAudioError.message("LAME is not installed. Run brew install lame, then try MP3 again.")
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: lamePath)
        process.arguments = ["-b", "320", "-h", "--cbr", wavURL.path, mp3URL.path]
        let pipe = Pipe()
        process.standardError = pipe
        process.standardOutput = pipe
        try process.run()
        process.waitUntilExit()
        if process.terminationStatus != 0 {
            let output = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            throw CoreAudioError.message("MP3 encoding failed. \(output)")
        }
    }
}
