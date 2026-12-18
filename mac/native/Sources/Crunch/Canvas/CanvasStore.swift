import Foundation

/// A set of layer changes: id → the layer after the change, or nil when it is deleted.
typealias Change = [String: CanvasItem?]

/// The open board's layers, selection, groups and undo history, and saving them
///. Main thread only.
final class CanvasStore {
    struct Entry { var before: Change; var after: Change }
    final class History { var undo: [Entry] = []; var redo: [Entry] = [] }
    /// Undo history per board, kept for the whole session (survives switching boards).
    private static var histories: [String: History] = [:]

    let boardId: String
    let history: History
    private(set) var items: [String: CanvasItem] = [:]
    private(set) var sorted: [CanvasItem] = []
    private(set) var selection: Set<String> = []
    private(set) var groups: [String: String] = [:]
    private(set) var loaded = false

    /// Layers changed (also during live gestures, which aren't saved yet).
    var onItems: ((Change, _ reset: Bool) -> Void)?
    var onSelection: ((Set<String>) -> Void)?
    var onGroups: (([String: String]) -> Void)?
    var onToast: ((String, Bool) -> Void)?

    /// A new text box still being typed: not saved until it has text.
    var newTextId: String?

    init(boardId: String) {
        self.boardId = boardId
        if let h = Self.histories[boardId] { history = h } else { history = History(); Self.histories[boardId] = history }
    }

    // MARK: Loading

    func load(done: @escaping () -> Void) {
        CanvasAPI.board(boardId) { [weak self] list, groups in
            guard let self, let list else { return }
            var next = Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) })
            // Keep anything added while the board was still loading.
            for (id, it) in self.items { next[id] = it }
            self.groups = groups ?? [:]
            self.replaceAll(next)
            self.loaded = true
            self.onGroups?(self.groups)
            done()
        }
    }

    /// After a failed save, reload from the server once every queued write has finished, so the
    /// screen never shows unsaved state. A text box still being typed survives.
    func resync() {
        Saver.shared.after { [weak self] in
            guard let self else { return }
            CanvasAPI.board(self.boardId) { [weak self] list, _ in
                guard let self, let list else { return }
                var next = Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) })
                if let id = self.newTextId, let typing = self.items[id] { next[id] = typing }
                self.replaceAll(next)
            }
        }
    }

    private func replaceAll(_ next: [String: CanvasItem]) {
        items = next
        resort()
        let gone = selection.filter { items[$0] == nil }
        if !gone.isEmpty { selection.subtract(gone); onSelection?(selection) }
        onItems?([:], true)
    }

    private func resort() { sorted = items.values.sorted { $0.z < $1.z } }

    // MARK: Changes

    /// Show a change without saving it (live drags, previews).
    func show(_ change: Change) {
        var zChanged = false
        for (id, it) in change {
            if let it {
                if items[id]?.z != it.z { zChanged = true }
                items[id] = it
            } else {
                items[id] = nil
                zChanged = true
            }
        }
        let added = change.contains { id, it in it != nil && !sorted.contains(where: { $0.id == id }) }
        if zChanged || added { resort() } else {
            sorted = sorted.map { items[$0.id] ?? $0 }
        }
        onItems?(change, false)
    }

    /// Show and save.
    func apply(_ change: Change) {
        show(change)
        persist(change)
    }

    /// One undo step.
    func commit(before: Change, after: Change) {
        history.undo.append(Entry(before: before, after: after))
        if history.undo.count > 200 { history.undo.removeFirst() }
        history.redo.removeAll()
        apply(after)
    }

    func travel(undo: Bool) {
        guard let entry = undo ? history.undo.popLast() : history.redo.popLast() else { return }
        if undo { history.redo.append(entry) } else { history.undo.append(entry) }
        let target = undo ? entry.before : entry.after
        apply(target)
        select(Set(target.compactMap { $0.value == nil ? nil : $0.key }))
    }

    func persist(_ change: Change) {
        let valid = change.values.allSatisfy { it in
            guard let it else { return true }
            return [it.x, it.y, it.w, it.h, it.z, it.degrees].allSatisfy(\.isFinite)
        }
        guard valid else {
            onToast?("Couldn’t save", true)
            resync()
            return
        }
        Saver.shared.save(change) { [weak self] error in
            guard error != nil else { return }
            self?.onToast?("Couldn’t save", true)
            self?.resync()
        }
    }

    // MARK: Selection

    func select(_ ids: Set<String>) {
        let next = ids.filter { items[$0] != nil }
        guard next != selection else { return }
        selection = next
        onSelection?(selection)
    }

    /// The selection commands act on: locked layers stay put whatever is selected.
    var selectedItems: [CanvasItem] {
        selection.compactMap { items[$0] }.filter { !$0.isLocked }.sorted { $0.z < $1.z }
    }

    /// Expand ids to whole groups (clicking a grouped item picks its group, like Figma).
    /// Locked and hidden members stay out.
    func withGroups(_ ids: Set<String>) -> Set<String> {
        var out = ids
        let gids = Set(ids.compactMap { items[$0]?.groupId }.filter { !$0.isEmpty })
        if !gids.isEmpty {
            for it in items.values where it.groupId.map(gids.contains) == true && it.selectable { out.insert(it.id) }
        }
        return out
    }

    var maxZ: Double { items.values.reduce(0) { max($0, $1.z) } }

    // MARK: Groups

    func saveGroup(_ id: String, _ name: String) {
        groups[id] = name
        onGroups?(groups)
        CanvasAPI.saveGroup(id: id, name: name, board: boardId) { [weak self] error in
            if error != nil { self?.onToast?("Couldn’t save", true) }
        }
    }

    /// Copies of a whole group become a new group; copies of part of a group stay in it.
    func remapGroups(_ copies: [CanvasItem], originals: [CanvasItem]) -> [CanvasItem] {
        let all = Array(items.values)
        var map: [String: String] = [:]
        return copies.map { c in
            guard let g = c.groupId, !g.isEmpty else { return c }
            let inOriginals = originals.filter { $0.groupId == g }.count
            let inAll = all.filter { $0.groupId == g }.count
            if inOriginals < inAll { return c }
            let ng = map[g] ?? {
                let n = UUID().uuidString.lowercased()
                map[g] = n
                saveGroup(n, "\(groups[g] ?? "Group") copy")
                return n
            }()
            var copy = c
            copy.groupId = ng
            return copy
        }
    }

    // MARK: Commands

    private func asChange(_ list: [CanvasItem]) -> Change { Dictionary(uniqueKeysWithValues: list.map { ($0.id, Optional($0)) }) }

    func patch(_ ids: [String], _ fn: (CanvasItem) -> CanvasItem) {
        let cur = ids.compactMap { items[$0] }
        guard !cur.isEmpty else { return }
        commit(before: asChange(cur), after: asChange(cur.map(fn)))
    }

    func align(_ mode: String) {
        let sel = selectedItems
        let out = mode == "dx" ? Geo.distribute(sel, horizontal: true) : mode == "dy" ? Geo.distribute(sel, horizontal: false) : Geo.align(sel, mode)
        commit(before: asChange(sel), after: asChange(out))
    }

    func group() {
        let sel = selectedItems
        guard sel.count >= 2 else { return }
        let gid = UUID().uuidString.lowercased()
        saveGroup(gid, "Group \(groups.count + 1)")
        commit(before: asChange(sel), after: asChange(sel.map { var i = $0; i.groupId = gid; return i }))
    }

    func ungroup() {
        let sel = selectedItems.filter { $0.groupId?.isEmpty == false }
        guard !sel.isEmpty else { return }
        commit(before: asChange(sel), after: asChange(sel.map { var i = $0; i.groupId = nil; return i }))
    }

    func toggle(_ ids: [String], flag: String) {
        let cur = ids.compactMap { items[$0] }
        let on = !cur.allSatisfy { flag == "locked" ? $0.isLocked : $0.isHidden }
        patch(ids) { var i = $0; if flag == "locked" { i.locked = on } else { i.hidden = on }; return i }
        if on, flag == "hidden" { select(selection.subtracting(ids)) }
    }

    /// Move layers above/below another layer in the stack.
    func reorder(_ dragIds: [String], target: String, above: Bool) {
        let all = items.values.filter { !dragIds.contains($0.id) }.sorted { $0.z < $1.z }
        guard let ti = all.firstIndex(where: { $0.id == target }) else { return }
        let moving = dragIds.compactMap { items[$0] }.sorted { $0.z < $1.z }
        let n = Double(moving.count)
        let lo = above ? all[ti].z : (ti > 0 ? all[ti - 1].z : all[ti].z - n - 1)
        let hi = above ? (ti < all.count - 1 ? all[ti + 1].z : all[ti].z + n + 1) : all[ti].z
        commit(before: asChange(moving), after: asChange(moving.enumerated().map { k, i in
            var c = i; c.z = lo + (hi - lo) * Double(k + 1) / (n + 1); return c
        }))
    }

    func deleteSelection() {
        let sel = selectedItems
        guard !sel.isEmpty else { return }
        commit(before: asChange(sel), after: Dictionary(uniqueKeysWithValues: sel.map { ($0.id, nil as CanvasItem?) }))
        select([])
    }

    func duplicate(offset: Double) {
        let sel = selectedItems
        guard !sel.isEmpty else { return }
        var z = maxZ
        let copies = remapGroups(sel.map { i in
            var c = i; c.id = UUID().uuidString.lowercased(); c.x += offset; c.y += offset; z += 1; c.z = z; return c
        }, originals: sel)
        commit(before: Dictionary(uniqueKeysWithValues: copies.map { ($0.id, nil as CanvasItem?) }), after: asChange(copies))
        select(Set(copies.map(\.id)))
    }

    /// Layers copied with ⌘C (from this canvas or another), added as new layers: moved so their
    /// middle is at `center`, above everything, in new groups of the same names. One undo step.
    func paste(_ src: [CanvasItem], groupNames: [String: String], center: CGPoint) {
        guard let b = Geo.boundsOf(src) else { return }
        let dx = center.x - b.midX, dy = center.y - b.midY
        var z = maxZ
        var newGroups: [String: String] = [:]
        let copies: [CanvasItem] = src.sorted { $0.z < $1.z }.map { i in
            var c = i
            c.id = UUID().uuidString.lowercased()
            c.projectId = boardId
            c.x += dx; c.y += dy
            z += 1; c.z = z
            if let g = i.groupId, !g.isEmpty {
                c.groupId = newGroups[g] ?? {
                    let n = UUID().uuidString.lowercased()
                    newGroups[g] = n
                    saveGroup(n, groupNames[g] ?? "Group")
                    return n
                }()
            }
            return c
        }
        commit(before: Dictionary(uniqueKeysWithValues: copies.map { ($0.id, nil as CanvasItem?) }), after: asChange(copies))
        select(Set(copies.map(\.id)))
    }

    func restack(front: Bool) {
        let sel = selectedItems
        guard !sel.isEmpty else { return }
        var z = front ? maxZ : (items.values.map(\.z).min() ?? 0) - Double(sel.count) - 1
        commit(before: asChange(sel), after: asChange(sel.map { var c = $0; z += 1; c.z = z; return c }))
    }

    func rotate(by: Double?) {
        let sel = selectedItems
        guard !sel.isEmpty else { return }
        commit(before: asChange(sel), after: asChange(sel.map { var c = $0; c.rotation = by.map { Geo.normDeg(c.degrees + $0) } ?? 0; return c }))
    }

    private var lastNudge: (key: String, t: Double, count: Int)?
    /// A run of nudges on the same selection is one undo step.
    func nudge(dx: Double, dy: Double, zoom: Double) {
        let sel = selectedItems
        guard !sel.isEmpty else { return }
        let k = 1 / zoom
        let after = asChange(sel.map { var c = $0; c.x += dx * k; c.y += dy * k; return c })
        let key = sel.map(\.id).joined(separator: ",")
        let now = Date().timeIntervalSince1970
        if let last = lastNudge, last.key == key, now - last.t < 1, history.undo.count == last.count, !history.undo.isEmpty {
            history.undo[history.undo.count - 1].after = after
            lastNudge = (key, now, history.undo.count)
            apply(after)
            return
        }
        commit(before: asChange(sel), after: after)
        lastNudge = (key, now, history.undo.count)
    }

    /// Live edits (scrubbing a number in the Design tab) shown without saving, then one undo step.
    private var previewBase: Change?
    /// The layers as they were when the running preview began (the Design tab builds from these).
    var previewBaseItems: [String: CanvasItem] { (previewBase ?? [:]).compactMapValues { $0 } }
    func preview(_ ids: [String], _ fn: (CanvasItem) -> CanvasItem) {
        var base = previewBase ?? [:]
        // Layers join as they first change: a drag starts with nothing changed yet.
        for id in ids where base[id] == nil { if let it = items[id] { base[id] = it } }
        guard !base.isEmpty else { return }
        previewBase = base
        // One that is back where it began is left out of `ids`: it shows as it was.
        let changed = Set(ids)
        var change: Change = [:]
        for (id, it) in base { if let it { change[id] = changed.contains(id) ? fn(it) : it } }
        show(change)
    }
    func endPreview() {
        guard let base = previewBase else { return }
        previewBase = nil
        // Nothing changed in the end: no undo step.
        guard base.contains(where: { items[$0.key] != $0.value }) else { return }
        commit(before: base, after: Dictionary(uniqueKeysWithValues: base.keys.map { ($0, items[$0]) }))
    }

    /// Layers came back from Recently deleted: old undo steps may describe a state that no longer exists.
    func forgetHistory() {
        history.undo.removeAll()
        history.redo.removeAll()
    }
}

/// Writes layer changes to the library, one at a time and in order.
final class Saver {
    static let shared = Saver()
    private let queue = DispatchQueue(label: "Crunch saving")
    private var outbox: Change = [:]
    private var waiting: [(String?) -> Void] = []
    private var scheduled = false

    /// Changes made in the same moment are sent together; the latest version of each layer wins.
    func save(_ change: Change, done: @escaping (String?) -> Void) {
        outbox.merge(change) { _, new in new }
        waiting.append(done)
        guard !scheduled else { return }
        scheduled = true
        DispatchQueue.main.async { self.send() }
    }

    private func send() {
        scheduled = false
        let change = outbox
        let calls = waiting
        outbox = [:]
        waiting = []
        let ups = change.values.compactMap { $0 }
        let dels = change.compactMap { $0.value == nil ? $0.key : nil }
        queue.async {
            var error: String?
            if !ups.isEmpty { error = CanvasAPI.syncPut(ups) }
            if error == nil, !dels.isEmpty { error = CanvasAPI.syncDelete(dels) }
            DispatchQueue.main.async { calls.forEach { $0(error) } }
        }
    }

    /// Runs `f` on the main thread once everything queued so far has been written.
    func after(_ f: @escaping () -> Void) {
        queue.async { DispatchQueue.main.async(execute: f) }
    }

    /// Send what is waiting and block until written (quitting, switching boards).
    func flush() {
        if scheduled { send() }
        queue.sync {}
    }
}
