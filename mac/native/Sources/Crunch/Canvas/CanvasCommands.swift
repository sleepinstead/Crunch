import AppKit

/// Commands from the interface (keyboard shortcuts, the menu bar, the dock, the sidebar, menus).
extension CanvasView {
    func command(_ op: String, _ args: [String: Any]) {
        // Mid-drag, resize or rotate, only Escape and Space apply.
        if gesture != nil, op != "escape", op != "space" { return }
        let ids = args["ids"] as? [String] ?? []
        switch op {
        case "zoomBy": zoomBy(args["value"] as? Double ?? 1)
        case "zoomTo": zoomTo(args["value"] as? Double ?? 1)
        case "zoomToFit": zoomToFit()
        case "focus": focus(ids: ids)
        case "reveal": if let b = Geo.boundsOf(items.filter { ids.contains($0.id) }) { reveal(b) }
        case "space": setSpace(args["down"] as? Bool ?? false)
        case "reload": reload()
        case "escape":
            if cancelGesture() { return }
            if editor != nil { finishEdit() } else if textTool { setTextTool(false) } else if args["settingsOpen"] as? Bool != true { store?.select([]) }
        case "select":
            guard let store else { return }
            if args["how"] as? String == "toggle" {
                var next = store.selection
                let allIn = ids.allSatisfy { next.contains($0) }
                for id in ids { if allIn { next.remove(id) } else { next.insert(id) } }
                store.select(next)
            } else { store.select(Set(ids)) }
        case "selectAll": store?.select(Set(items.filter(\.selectable).map(\.id)))
        case "undo": finishEdit(); store?.travel(undo: true)
        case "redo": finishEdit(); store?.travel(undo: false)
        case "delete": store?.deleteSelection()
        case "duplicate": store?.duplicate(offset: 24 / view.zoom)
        case "group": store?.group()
        case "ungroup": store?.ungroup()
        case "align": store?.align(args["mode"] as? String ?? "left")
        case "toggleFlag": store?.toggle(ids.isEmpty ? Array(store?.selection ?? []) : ids, flag: args["flag"] as? String ?? "locked")
        case "restack": store?.restack(front: args["where"] as? String != "back")
        case "rotate":
            if let by = args["by"] as? Double { store?.rotate(by: by) } else { store?.rotate(by: nil) }
        case "nudge": store?.nudge(dx: args["dx"] as? Double ?? 0, dy: args["dy"] as? Double ?? 0, zoom: view.zoom)
        case "reorder": store?.reorder(ids, target: args["target"] as? String ?? "", above: args["place"] as? String == "above")
        case "patch", "preview":
            guard let store, let patches = args["patches"] as? [String: [String: Any]] else { return }
            let targets = Array(patches.keys)
            // A text layer whose font changes takes the size its text now needs.
            let fn: (CanvasItem) -> CanvasItem = { old in
                var it = Self.merge(old, patches[old.id] ?? [:])
                if it.isText, !it.isBox, it.fontFamily != old.fontFamily || it.fontWeight != old.fontWeight || it.fontSize != old.fontSize {
                    let s = Fonts.measure(it.text ?? "", size: it.fontSize ?? 24, weight: it.fontWeight ?? 500, family: it.fontFamily)
                    it.w = s.width; it.h = s.height
                }
                return it
            }
            if op == "patch" { store.patch(targets, fn) } else { store.preview(targets, fn) }
        case "previewEnd": store?.endPreview()
        case "renameGroup": if let id = args["id"] as? String { store?.saveGroup(id, args["name"] as? String ?? "") }
        case "textTool": setTextTool(args["on"] as? Bool ?? !textTool)
        case "editText":
            if let store, store.selection.count == 1, let id = store.selection.first, store.items[id]?.isText == true, store.items[id]?.isLine == false { startEdit(id) }
        case "addNote":
            createNote(at: (args["wx"] as? Double).flatMap { x in (args["wy"] as? Double).map { CGPoint(x: x, y: $0) } })
        case "noteStyle": styleNotes(args)
        case "addShape":
            createShape(args["type"] as? String ?? "square", at: (args["wx"] as? Double).flatMap { x in (args["wy"] as? Double).map { CGPoint(x: x, y: $0) } })
        case "createText":
            if let wx = args["wx"] as? Double, let wy = args["wy"] as? Double { createText(at: CGPoint(x: wx, y: wy)) }
        default: break
        }
    }

    /// A layer with some fields replaced (the Design tab's edits).
    static func merge(_ it: CanvasItem, _ fields: [String: Any]) -> CanvasItem {
        guard !fields.isEmpty, let data = try? JSONEncoder().encode(it),
              var obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return it }
        for (k, v) in fields where k != "id" && k != "projectId" {
            if v is NSNull { obj.removeValue(forKey: k) } else { obj[k] = v }
        }
        guard let out = try? JSONSerialization.data(withJSONObject: obj), let merged = try? JSONDecoder().decode(CanvasItem.self, from: out) else { return it }
        return merged
    }
}
