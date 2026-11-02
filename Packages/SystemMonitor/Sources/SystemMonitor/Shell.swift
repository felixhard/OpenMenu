import Foundation

/// Runs a system tool and captures its output, killing it if it overruns.
enum Shell {
    struct Result {
        let status: Int32
        let output: String
    }

    /// Returns nil when the tool can't launch or runs past `timeout`.
    static func run(_ path: String, _ arguments: [String], timeout: TimeInterval) -> Result? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice

        guard (try? process.run()) != nil else { return nil }

        // Drain on another thread: a full pipe would block the tool forever.
        final class Box: @unchecked Sendable { var data = Data() }
        let box = Box()
        let drained = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .utility).async {
            box.data = pipe.fileHandleForReading.readDataToEndOfFile()
            drained.signal()
        }

        guard drained.wait(timeout: .now() + timeout) == .success else {
            process.terminate()
            return nil
        }
        process.waitUntilExit()
        return Result(status: process.terminationStatus,
                      output: String(decoding: box.data, as: UTF8.self))
    }
}
