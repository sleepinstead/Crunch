import AppKit
import Foundation

/// Updates from GitHub Releases, the same way every Crunch version has done them (README › Updates):
/// every release carries Crunch-<version>.dmg, Crunch.app.tar.gz and latest.json; the bundle is installed
/// only when its signature matches the updater key in Info.plist (`CrunchUpdatePublicKey`).
/// Nothing else is sent anywhere: no identifiers, no telemetry.
///
/// The interface asks through: update_current, update_check, update_versions, update_progress,
/// and the two steps of updating, as macOS does it: update_download fetches and verifies a version
/// and stops ("ready"); update_apply installs it and restarts. update_cancel stops a download or
/// drops a downloaded update.
final class Updater: NSObject, URLSessionDownloadDelegate {
    struct Failure: Error { let message: String }

    private static let repo = "sleepinstead/Crunch"
    private let env = ProcessInfo.processInfo.environment

    /// Where releases live. CRUNCH_UPDATE_BASE / CRUNCH_UPDATE_LIST point at a mock server for
    /// testing; a bundle from anywhere still needs a valid signature to be installed.
    private var base: String { env["CRUNCH_UPDATE_BASE"] ?? "https://github.com/\(Self.repo)/releases" }
    private var listURL: String { env["CRUNCH_UPDATE_LIST"] ?? "https://api.github.com/repos/\(Self.repo)/releases?per_page=50" }

    var current: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0" }
    private var publicKey: String { Bundle.main.object(forInfoDictionaryKey: "CrunchUpdatePublicKey") as? String ?? "" }

    // Download and install progress, polled by the update dialog.
    private let lock = NSLock()
    private var progress: [String: Any] = ["stage": "idle", "downloaded": 0, "total": NSNull(), "error": NSNull()]
    private func setProgress(_ f: (inout [String: Any]) -> Void) { lock.lock(); f(&progress); lock.unlock() }
    private var downloadDone: ((Result<URL, Failure>) -> Void)?
    private var session: URLSession?
    /// A downloaded, verified update waiting for Install & Restart.
    private var ready: (version: String, file: URL)?

    func handle(_ cmd: String, args: [String: Any], reply: @escaping (Result<Any?, Failure>) -> Void) {
        switch cmd {
        case "update_current": reply(.success(current))
        case "update_progress": lock.lock(); let p = progress; lock.unlock(); reply(.success(p))
        case "update_check": check(reply)
        case "update_versions": versions(reply)
        case "update_download":
            guard let v = args["version"] as? String, Self.parse(v) != nil else { return reply(.failure(Failure(message: "That isn't a version number."))) }
            download(v, reply)
        case "update_apply": apply(reply)
        case "update_cancel": cancel(); reply(.success(NSNull()))
        default: reply(.failure(Failure(message: "Unknown command \(cmd).")))
        }
    }

    // MARK: Versions

    static func parse(_ v: String) -> [Int]? {
        let core = v.trimmingCharacters(in: CharacterSet(charactersIn: "v")).split(separator: "-").first ?? ""
        let parts = core.split(separator: ".").map { Int($0) }
        guard parts.count == 3, parts.allSatisfy({ $0 != nil }) else { return nil }
        return parts.map { $0! }
    }

    static func newer(_ a: String, than b: String) -> Bool {
        guard let x = parse(a), let y = parse(b) else { return false }
        return x.lexicographicallyPrecedes(y) == false && x != y
    }

    // MARK: Network

    private func short(_ e: Error) -> Failure {
        let ns = e as NSError
        if ns.domain == NSURLErrorDomain { return Failure(message: "You're offline, or GitHub can't be reached right now.") }
        return Failure(message: e.localizedDescription)
    }

    private func get(_ urlString: String, json: Bool = true, done: @escaping (Result<Data, Failure>) -> Void) {
        guard let url = URL(string: urlString), Self.allowed(url) else { return done(.failure(Failure(message: "Updates must come over https."))) }
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.setValue("Crunch-Updater", forHTTPHeaderField: "User-Agent")
        if json { req.setValue("application/vnd.github+json, application/json", forHTTPHeaderField: "Accept") }
        URLSession.shared.dataTask(with: req) { data, response, error in
            if let error { return done(.failure(self.short(error))) }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 403 || status == 429 { return done(.failure(Failure(message: "GitHub is limiting requests right now. Try again in a while."))) }
            if status == 404 { return done(.failure(Failure(message: "That version isn't published."))) }
            guard (200..<300).contains(status), let data else { return done(.failure(Failure(message: "GitHub answered \(status)."))) }
            done(.success(data))
        }.resume()
    }

    /// https only, except a mock server on this Mac for testing.
    static func allowed(_ url: URL) -> Bool {
        url.scheme == "https" || (url.scheme == "http" && ["127.0.0.1", "localhost"].contains(url.host ?? ""))
    }

    private struct Manifest: Decodable {
        struct Platform: Decodable { let signature: String; let url: String }
        let version: String
        let notes: String?
        let pub_date: String?
        let platforms: [String: Platform]
    }

    private func manifest(_ version: String?, done: @escaping (Result<Manifest, Failure>) -> Void) {
        let url = version.map { "\(base)/download/v\($0)/latest.json" } ?? "\(base)/latest/download/latest.json"
        get(url) { r in
            done(r.flatMap { data in
                (try? JSONDecoder().decode(Manifest.self, from: data)).map { .success($0) } ?? .failure(Failure(message: "The update manifest couldn't be read."))
            })
        }
    }

    /// Is a newer version out? nil when this is the newest.
    private func check(_ reply: @escaping (Result<Any?, Failure>) -> Void) {
        manifest(nil) { r in
            switch r {
            case .failure(let e): reply(.failure(e))
            case .success(let m):
                guard Self.newer(m.version.trimmingCharacters(in: CharacterSet(charactersIn: "v")), than: self.current) else { return reply(.success(NSNull())) }
                reply(.success(["version": m.version, "current": self.current, "notes": m.notes ?? "", "date": m.pub_date ?? NSNull()] as [String: Any]))
            }
        }
    }

    private struct GhRelease: Decodable {
        struct Asset: Decodable { let name: String }
        let tag_name: String
        let body: String?
        let published_at: String?
        let draft: Bool
        let prerelease: Bool
        let assets: [Asset]
    }

    /// Every installable version, newest first. Read from the latest release's versions.json (a
    /// plain download); GitHub's API is the fallback, as it allows only 60 requests an hour.
    private func versions(_ reply: @escaping (Result<Any?, Failure>) -> Void) {
        struct Entry: Decodable { let version: String; let notes: String?; let date: String? }
        get("\(base)/latest/download/versions.json") { r in
            if case .success(let data) = r, let list = try? JSONDecoder().decode([Entry].self, from: data), !list.isEmpty {
                let out: [[String: Any]] = list.compactMap { e in
                    guard Self.parse(e.version) != nil else { return nil }
                    return ["version": e.version, "notes": e.notes ?? "", "date": e.date ?? NSNull(), "installed": e.version == self.current]
                }
                return reply(.success(out))
            }
            self.versionsFromAPI(reply)
        }
    }

    private func versionsFromAPI(_ reply: @escaping (Result<Any?, Failure>) -> Void) {
        get(listURL) { r in
            switch r {
            case .failure(let e): reply(.failure(e))
            case .success(let data):
                guard let list = try? JSONDecoder().decode([GhRelease].self, from: data) else { return reply(.failure(Failure(message: "The list of versions couldn't be read."))) }
                let out: [[String: Any]] = list.compactMap { rel in
                    guard !rel.draft, !rel.prerelease, rel.assets.contains(where: { $0.name == "latest.json" }) else { return nil }
                    let v = rel.tag_name.hasPrefix("v") ? String(rel.tag_name.dropFirst()) : rel.tag_name
                    guard Self.parse(v) != nil else { return nil }
                    return ["version": v, "notes": rel.body ?? "", "date": rel.published_at ?? NSNull(), "installed": v == self.current]
                }
                reply(.success(out))
            }
        }
    }

    // MARK: Install

    /// Download and verify `version` (any listed version, older ones too), then stop: stage
    /// "ready" until update_apply.
    private func download(_ version: String, _ reply: @escaping (Result<Any?, Failure>) -> Void) {
        cancel()
        setProgress { $0 = ["stage": "downloading", "downloaded": 0, "total": NSNull(), "error": NSNull()] }
        let fail: (Failure) -> Void = { e in
            self.setProgress { $0["stage"] = "failed"; $0["error"] = e.message }
            reply(.failure(e))
        }
        guard version != current else { return fail(Failure(message: "Version \(version) is already installed.")) }
        manifest(version) { r in
            guard case .success(let m) = r else { if case .failure(let e) = r { fail(e) }; return }
            guard m.version.trimmingCharacters(in: CharacterSet(charactersIn: "v")) == version,
                  let platform = m.platforms["darwin-aarch64"] ?? m.platforms["darwin-aarch64-app"],
                  let url = URL(string: platform.url), Self.allowed(url) else {
                return fail(Failure(message: "That release has no Mac update for this version."))
            }
            self.fetch(url) { result in
                switch result {
                case .failure(let e): fail(e)
                case .success(let file):
                    if let why = Core.verifyUpdate(file: file, signature: platform.signature, publicKey: self.publicKey, version: version) {
                        NSLog("Crunch: update rejected: \(why)")
                        try? FileManager.default.removeItem(at: file)
                        return fail(Failure(message: "The update's signature didn't match, so it wasn't installed."))
                    }
                    self.lock.lock(); self.ready = (version, file); self.lock.unlock()
                    self.setProgress { $0["stage"] = "ready" }
                    reply(.success(NSNull()))
                }
            }
        }
    }

    /// Install the downloaded update and restart into it.
    private func apply(_ reply: @escaping (Result<Any?, Failure>) -> Void) {
        lock.lock(); let r = ready; ready = nil; lock.unlock()
        guard let r else { return reply(.failure(Failure(message: "Download the update first."))) }
        setProgress { $0["stage"] = "installing" }
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try Self.replaceApp(with: r.file)
            } catch {
                let message = "Couldn't install the update: \(error.localizedDescription)"
                self.setProgress { $0["stage"] = "failed"; $0["error"] = message }
                return reply(.failure(Failure(message: message)))
            }
            self.setProgress { $0["stage"] = "restarting" }
            reply(.success(NSNull()))
            // Let the dialog show "Restarting…" before the window goes away.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { Self.relaunch() }
        }
    }

    /// Stop a download, or drop a downloaded update.
    func cancel() {
        session?.invalidateAndCancel()
        session = nil
        downloadDone = nil
        lock.lock(); let r = ready; ready = nil; lock.unlock()
        if let r { try? FileManager.default.removeItem(at: r.file) }
        setProgress { $0 = ["stage": "idle", "downloaded": 0, "total": NSNull(), "error": NSNull()] }
    }

    private func fetch(_ url: URL, done: @escaping (Result<URL, Failure>) -> Void) {
        downloadDone = done
        let session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)
        self.session = session
        var req = URLRequest(url: url, timeoutInterval: 600)
        req.setValue("Crunch-Updater", forHTTPHeaderField: "User-Agent")
        req.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
        session.downloadTask(with: req).resume()
        session.finishTasksAndInvalidate()
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        setProgress {
            $0["downloaded"] = totalBytesWritten
            $0["total"] = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : NSNull()
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { return finishDownload(.failure(Failure(message: "The download failed (\(status))."))) }
        // The system deletes `location` when this returns, so keep a copy.
        let keep = FileManager.default.temporaryDirectory.appendingPathComponent("Crunch-update-\(UUID().uuidString).tar.gz")
        do {
            try FileManager.default.moveItem(at: location, to: keep)
            finishDownload(.success(keep))
        } catch {
            finishDownload(.failure(Failure(message: error.localizedDescription)))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error, (error as NSError).code != NSURLErrorCancelled { finishDownload(.failure(short(error))) }
    }

    private func finishDownload(_ r: Result<URL, Failure>) {
        let done = downloadDone
        downloadDone = nil
        done?(r)
    }

    /// Unpacks the signed bundle next to this app and swaps it in.
    static func replaceApp(with archive: URL) throws {
        let fm = FileManager.default
        let current = Bundle.main.bundleURL
        let work = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: current, create: true)
        defer { try? fm.removeItem(at: work); try? fm.removeItem(at: archive) }
        let tar = Process()
        tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        tar.arguments = ["-xzf", archive.path, "-C", work.path]
        try tar.run()
        tar.waitUntilExit()
        guard tar.terminationStatus == 0,
              let app = try fm.contentsOfDirectory(at: work, includingPropertiesForKeys: nil).first(where: { $0.pathExtension == "app" }) else {
            throw Failure(message: "The update archive is incomplete.")
        }
        _ = try fm.replaceItemAt(current, withItemAt: app)
    }

    /// Opens the (new) app once this process has gone, so the one-copy rule doesn't stop it.
    static func relaunch() {
        let pid = ProcessInfo.processInfo.processIdentifier
        let sh = Process()
        sh.executableURL = URL(fileURLWithPath: "/bin/sh")
        sh.arguments = ["-c", "while kill -0 \(pid) 2>/dev/null; do sleep 0.1; done; /usr/bin/open \"$0\"", Bundle.main.bundleURL.path]
        try? sh.run()
        NSApp.terminate(nil)
    }
}

extension Updater.Failure: LocalizedError {
    var errorDescription: String? { message }
}
