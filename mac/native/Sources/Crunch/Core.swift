import CCrunch
import Foundation

/// The Rust core (../ffi): the library server, folder import and update signatures.
enum Core {
    private static func take(_ p: UnsafeMutablePointer<CChar>?) -> String? {
        guard let p else { return nil }
        defer { crunch_string_free(p) }
        return String(cString: p)
    }

    private static func json(_ s: String?) -> [String: Any] {
        guard let s, let d = s.data(using: .utf8), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else {
            return ["error": "The library sent an unreadable answer."]
        }
        return o
    }

    /// `~/Library/Application Support/Crunch`, or `CRUNCH_DATA_DIR` when set.
    static var libraryDir: URL {
        if let d = ProcessInfo.processInfo.environment["CRUNCH_DATA_DIR"], !d.isEmpty {
            return URL(fileURLWithPath: d, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Crunch", isDirectory: true)
    }

    /// Opens the library and serves its API on 127.0.0.1; the port, or the reason it failed.
    static func start() -> Result<Int, Updater.Failure> {
        let o = json(take(crunch_start(libraryDir.path)))
        if let port = o["port"] as? Int { return .success(port) }
        return .failure(Updater.Failure(message: o["error"] as? String ?? "Unknown error."))
    }

    static func stop() { crunch_stop() }

    static var dataDir: URL? { take(crunch_data_dir()).map { URL(fileURLWithPath: $0, isDirectory: true) } }

    static func importFolder(_ folder: URL) -> Result<String, Updater.Failure> {
        let o = json(take(crunch_import_folder(folder.path)))
        if let m = o["message"] as? String { return .success(m) }
        return .failure(Updater.Failure(message: o["error"] as? String ?? "Unknown error."))
    }

    /// nil when `file` carries a valid signature for `version`, otherwise why not.
    static func verifyUpdate(file: URL, signature: String, publicKey: String, version: String) -> String? {
        take(crunch_verify_update(file.path, signature, publicKey, version))
    }
}
