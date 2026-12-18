import Foundation
import UniformTypeIdentifiers

/// A board (the same shape as the library's `/api/projects`).
struct Project: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var position: Double?
    var pattern: String
    var bgColor: String
    var density: Double
    var view: BoardView
    /// Its own look, where it differs from the usual.
    var look: CanvasLook? = nil
    /// When it was last open (milliseconds).
    var usedAt: Double? = nil
    /// How many images are on it (in the list of canvases only).
    var imageCount: Int? = nil

    var board: Board { Board(id: id, pattern: pattern, bgColor: bgColor, density: density, strength: look?.strength ?? 1, view: view) }
}

/// What a canvas can have its own way: how strong its pattern is.
struct CanvasLook: Codable, Equatable {
    var strength: Double? = nil

    static func json(strength: Double) -> [String: Any] { strength == 1 ? [:] : ["strength": strength] }
}

struct Asset: Decodable {
    let id: String
    let src: String
    var width: Double
    var height: Double
    let sourceUrl: String?
    /// image | video | file (missing from an older library: an image).
    var kind: String? = nil
    var name: String? = nil
    var bytes: Double? = nil
    var mime: String? = nil
    /// A video's or file's preview, once one is saved.
    var thumb: String? = nil
}

struct TrashItem: Decodable, Identifiable, Equatable {
    let id: String
    let kind: String
    let text: String?
    let note: NoteStyle?
    let shape: ShapeStyle?
    let name: String?
    let projectId: String
    let projectName: String
    let projectExists: Bool
    let deletedAt: Double
    let src: String
    let width: Double
    let height: Double
    let sourceUrl: String?
    var thumb: String? = nil
    var fileName: String? = nil
    var fileBytes: Double? = nil
}

struct LibraryStats: Decodable { let images: Int; let bytes: Double; let projects: Int }

struct ImportResult: Decodable { let projects: Int; let items: Int; let images: Int; let trash: Int; let skippedImages: Int }

struct APIError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// The library server's API (core/src/server.rs), used by the native interface.
enum LibraryAPI {
    static var origin: URL { CanvasAPI.origin }

    private static func request(_ method: String, _ path: String, json: Any? = nil, body: Data? = nil, contentType: String? = nil, headers: [String: String] = [:]) async throws -> Data {
        var req = URLRequest(url: origin.appendingPathComponent(path))
        req.httpMethod = method
        req.setValue("1", forHTTPHeaderField: "X-Crunch")
        if let json {
            req.httpBody = try JSONSerialization.data(withJSONObject: json)
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        } else if let body {
            req.httpBody = body
            req.setValue(contentType ?? "application/octet-stream", forHTTPHeaderField: "Content-Type")
        }
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        req.timeoutInterval = 120
        let (data, status) = try await busyRetry { let (d, r) = try await URLSession.shared.data(for: req); return (d, (r as? HTTPURLResponse)?.statusCode ?? 0) }
        guard (200..<300).contains(status) else {
            struct E: Decodable { let error: String }
            throw APIError(message: (try? JSONDecoder().decode(E.self, from: data).error) ?? "Request failed (\(status))")
        }
        return data
    }

    /// Sends again, after a pause, while the library says it is busy (429: too many uploads or
    /// downloads at once, refused before any work was done).
    private static func busyRetry(_ send: () async throws -> (Data, Int)) async throws -> (Data, Int) {
        var attempt = 0
        while true {
            let (data, status) = try await send()
            guard status == 429, attempt < 20 else { return (data, status) }
            attempt += 1
            try await Task.sleep(nanoseconds: UInt64(min(2.0, 0.25 * Double(attempt)) * 1_000_000_000))
        }
    }

    private static func get<T: Decodable>(_ path: String, as: T.Type) async throws -> T {
        try JSONDecoder().decode(T.self, from: try await request("GET", path))
    }

    // Boards
    static func projects() async throws -> [Project] { try await get("api/projects", as: [Project].self) }
    static func createProject(_ fields: [String: Any]) async throws -> Project {
        try JSONDecoder().decode(Project.self, from: try await request("POST", "api/projects", json: fields))
    }
    static func duplicateProject(_ id: String) async throws -> Project {
        try JSONDecoder().decode(Project.self, from: try await request("POST", "api/projects/\(id)/duplicate", json: [:] as [String: Any]))
    }
    /// A canvas's layers, as the library sends them.
    static func itemsData(_ id: String) async throws -> Data { try await request("GET", "api/projects/\(id)/items") }
    static func updateProject(_ id: String, _ patch: [String: Any]) async throws {
        _ = try await request("PATCH", "api/projects/\(id)", json: patch)
    }
    static func deleteProject(_ id: String) async throws { _ = try await request("DELETE", "api/projects/\(id)") }

    // Settings
    static func settings() async throws -> [String: Any] {
        (try JSONSerialization.jsonObject(with: try await request("GET", "api/settings")) as? [String: Any]) ?? [:]
    }
    static func updateSettings(_ patch: [String: Any]) async throws { _ = try await request("PATCH", "api/settings", json: patch) }
    static func stats() async throws -> LibraryStats { try await get("api/stats", as: LibraryStats.self) }

    // Recently deleted
    static func reorderProjects(_ ids: [String]) async throws { _ = try await request("POST", "api/projects/reorder", json: ["ids": ids]) }
    static func trash() async throws -> [TrashItem] { try await get("api/trash", as: [TrashItem].self) }
    struct Restored: Decodable { struct R: Decodable { let id: String; let projectId: String }; let restored: [R] }
    static func restore(_ ids: [String], fallback: String) async throws -> Restored {
        try JSONDecoder().decode(Restored.self, from: try await request("POST", "api/trash/restore", json: ["ids": ids, "fallbackProjectId": fallback]))
    }
    static func purge(ids: [String]) async throws { _ = try await request("DELETE", "api/trash", json: ["ids": ids]) }
    static func purge(before: Double) async throws { _ = try await request("DELETE", "api/trash", json: ["before": before]) }

    // Adding images
    static func asset(_ id: String) async throws -> Asset { try await get("api/assets/\(id)", as: Asset.self) }
    static func upload(_ data: Data, type: String, sourceUrl: String? = nil) async throws -> Asset {
        var headers: [String: String] = [:]
        if let sourceUrl { headers["X-Source-Url"] = sourceUrl.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(.init(charactersIn: "-._~"))) }
        return try JSONDecoder().decode(Asset.self, from: try await request("POST", "api/assets/upload", body: data, contentType: type, headers: headers))
    }
    /// A video or any other file (or an image), streamed from disk: at most 2 GB.
    static func uploadFile(_ file: URL, name: String, size: CGSize?) async throws -> Asset {
        var req = URLRequest(url: origin.appendingPathComponent("api/assets/file"))
        req.httpMethod = "POST"
        req.setValue("1", forHTTPHeaderField: "X-Crunch")
        req.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        req.setValue(name.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(.init(charactersIn: "-._~"))), forHTTPHeaderField: "X-File-Name")
        if let size, size.width >= 1, size.height >= 1 {
            req.setValue("\(Int(size.width.rounded()))", forHTTPHeaderField: "X-Width")
            req.setValue("\(Int(size.height.rounded()))", forHTTPHeaderField: "X-Height")
        }
        req.timeoutInterval = 1800
        let (data, status) = try await busyRetry { let (d, r) = try await URLSession.shared.upload(for: req, fromFile: file); return (d, (r as? HTTPURLResponse)?.statusCode ?? 0) }
        guard (200..<300).contains(status) else {
            struct E: Decodable { let error: String }
            throw APIError(message: (try? JSONDecoder().decode(E.self, from: data).error) ?? "Upload failed (\(status))")
        }
        return try JSONDecoder().decode(Asset.self, from: data)
    }

    /// Save a video's or file's preview (PNG or JPEG, at most 1024 px): its `/files/thumbs/…` path.
    static func putThumb(_ assetId: String, _ data: Data) async throws -> String {
        struct T: Decodable { let thumb: String }
        return try JSONDecoder().decode(T.self, from: try await request("PUT", "api/assets/\(assetId)/thumb", body: data, contentType: "image/png")).thumb
    }

    static func assetFromURL(_ url: String) async throws -> Asset {
        try JSONDecoder().decode(Asset.self, from: try await request("POST", "api/assets/url", json: ["url": url]))
    }

    // Export and import
    /// Everything, or one canvas.
    /// The whole library (nil), or just these canvases.
    static func export(canvases ids: [String]? = nil, to dest: URL) async throws {
        var url = origin.appendingPathComponent(ids?.count == 1 ? "api/projects/\(ids![0])/export" : "api/export")
        if let ids, ids.count > 1, var c = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            c.queryItems = [URLQueryItem(name: "ids", value: ids.joined(separator: ","))]
            url = c.url ?? url
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 600
        let (tmp, response) = try await URLSession.shared.download(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw APIError(message: "Export failed (\(status))") }
        if FileManager.default.fileExists(atPath: dest.path) { try FileManager.default.removeItem(at: dest) }
        try FileManager.default.moveItem(at: tmp, to: dest)
    }
    static func importLibrary(from file: URL) async throws -> ImportResult {
        var req = URLRequest(url: origin.appendingPathComponent("api/import"))
        req.httpMethod = "POST"
        req.setValue("1", forHTTPHeaderField: "X-Crunch")
        req.setValue("application/x-tar", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 600
        let (data, response) = try await URLSession.shared.upload(for: req, fromFile: file)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            struct E: Decodable { let error: String }
            throw APIError(message: (try? JSONDecoder().decode(E.self, from: data).error) ?? "Import failed (\(status))")
        }
        return try JSONDecoder().decode(ImportResult.self, from: data)
    }
}
