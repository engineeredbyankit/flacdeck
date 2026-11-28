import Foundation

/// Debug-only log. Every line also goes to `.debug/flacdeck.log` in the project folder,
/// so playback can be checked without reading Xcode's console. Release builds log nothing.
nonisolated enum DebugLog {
    #if DEBUG
    /// `<project>/.debug`, found from this source file's path at build time.
    static let folder: URL = {
        let projectRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // Support
            .deletingLastPathComponent()   // FlacDeck (sources)
            .deletingLastPathComponent()   // project folder
        let folder = projectRoot.appending(path: ".debug", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()

    private static let queue = DispatchQueue(label: "com.engineeredbyankit.flacdeck.debuglog")
    private static let fileURL = folder.appending(path: "flacdeck.log")
    #endif

    /// Marks a new app launch in the log and starts a fresh file once it gets big.
    static func startSession() {
        #if DEBUG
        queue.async {
            let size = (try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.size] as? Int) ?? 0
            if size > 4_000_000 {
                try? FileManager.default.removeItem(at: fileURL)
            }
        }
        log("===== FlacDeck launched =====")
        let info = Bundle.main.infoDictionary ?? [:]
        let xcode = info["DTXcode"] as? String ?? "?"
        let xcodeBuild = info["DTXcodeBuild"] as? String ?? "?"
        let sdk = info["DTSDKName"] as? String ?? "?"
        log("macOS \(ProcessInfo.processInfo.operatingSystemVersionString), Xcode \(xcode) (\(xcodeBuild)), SDK \(sdk)")
        #endif
    }

    static func log(_ message: @autoclosure () -> String, file: String = #fileID) {
        #if DEBUG
        let time = Date().formatted(.iso8601.time(includingFractionalSeconds: true))
        let name = file.split(separator: "/").last.map(String.init) ?? file
        let line = "\(time) [\(name)] \(message())\n"
        print(line, terminator: "")
        queue.async { append(line) }
        #endif
    }

    #if DEBUG
    private static func append(_ line: String) {
        let data = Data(line.utf8)
        if let handle = try? FileHandle(forWritingTo: fileURL) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: fileURL)
        }
    }
    #endif
}
