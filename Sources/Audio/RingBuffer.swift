import Foundation

final class StereoRingBuffer: @unchecked Sendable {
    private let capacityFrames: Int
    private let storage: UnsafeMutablePointer<Float>
    private var writeIndex = 0
    private var readIndex = 0
    private var availableFrames = 0
    private var lock = os_unfair_lock()
    private(set) var overflowFrames = 0

    init(capacityFrames: Int) {
        self.capacityFrames = capacityFrames
        self.storage = .allocate(capacity: capacityFrames * 2)
        self.storage.initialize(repeating: 0, count: capacityFrames * 2)
    }

    deinit {
        storage.deinitialize(count: capacityFrames * 2)
        storage.deallocate()
    }

    func write(left: UnsafePointer<Float>, right: UnsafePointer<Float>?, frames: Int, stride: Int) {
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }

        for frame in 0..<frames {
            if availableFrames == capacityFrames {
                overflowFrames += frames - frame
                return
            }
            let source = frame * stride
            storage[writeIndex * 2] = left[source]
            storage[writeIndex * 2 + 1] = right?[source] ?? left[source]
            writeIndex = (writeIndex + 1) % capacityFrames
            availableFrames += 1
        }
    }

    func writeInterleavedMaster(_ samples: UnsafePointer<Float>, frames: Int, channels: Int) {
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }

        let channelCount = max(channels, 1)
        for frame in 0..<frames {
            if availableFrames == capacityFrames {
                overflowFrames += frames - frame
                return
            }
            let base = frame * channelCount
            let left = samples[base]
            let right = channelCount > 1 ? samples[base + 1] : left
            storage[writeIndex * 2] = left
            storage[writeIndex * 2 + 1] = right
            writeIndex = (writeIndex + 1) % capacityFrames
            availableFrames += 1
        }
    }

    func read(into destination: UnsafeMutablePointer<Float>, maxFrames: Int) -> Int {
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }

        let frames = min(maxFrames, availableFrames)
        for frame in 0..<frames {
            destination[frame * 2] = storage[readIndex * 2]
            destination[frame * 2 + 1] = storage[readIndex * 2 + 1]
            readIndex = (readIndex + 1) % capacityFrames
        }
        availableFrames -= frames
        return frames
    }
}
