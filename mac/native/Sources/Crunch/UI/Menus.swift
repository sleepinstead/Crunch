import AppKit
import SwiftUI

/// Right-click menus.
@MainActor
enum Menus {
    static func entries(for m: ContextMenuState, model: AppModel) -> [MenuEntry] {
        switch m.kind {
        case "custom": return m.custom ?? []
        case "canvas": return canvas(m, model)
        case "item": return item(model)
        case "card": return card(m, model)
        case "layer": return layer(m, model)
        default: return []
        }
    }

    private static func canvas(_ m: ContextMenuState, _ model: AppModel) -> [MenuEntry] {
        let at = Placement.world(m.world)
        return [
            MenuEntry(label: "Paste", icon: "ClipboardPaste", shortcut: "⌘V") { model.paste(at: at) },
            MenuEntry(label: "Upload images, videos or files…", icon: "Upload") { model.chooseUpload(at: at) },
            MenuEntry(label: "Add from URL…", icon: "Link2") { model.urlDialog = at },
            MenuEntry(label: "Add text", icon: "sf:textformat", shortcut: model.key("addText")) { model.cmd("createText", ["wx": m.world.x, "wy": m.world.y]) },
            MenuEntry(label: "Add sticky note", icon: "sf:note.text", shortcut: model.key("addNote")) { model.cmd("addNote", ["wx": m.world.x, "wy": m.world.y]) },
            MenuEntry(label: "Add shape", icon: "sf:square.on.circle", shortcut: model.key("addShape")) { model.openShapes(at: m.world) },
            .sep,
            MenuEntry(label: "Select all", icon: "MousePointer2", shortcut: "⌘A", disabled: model.items.isEmpty) { model.cmd("selectAll") },
            MenuEntry(label: "Zoom to fit", icon: "Maximize", shortcut: model.key("zoomToFit")) { model.cmd("zoomToFit") },
        ]
    }

    private static func item(_ model: AppModel) -> [MenuEntry] {
        let sel = model.selectedItems
        let one = sel.count == 1 ? sel[0] : nil
        let units = Set(sel.map { $0.groupId?.isEmpty == false ? $0.groupId! : $0.id }).count
        var out: [MenuEntry] = [
            MenuEntry(label: "Bring to front", icon: "ArrowUpToLine", shortcut: model.key("bringToFront")) { model.cmd("restack", ["where": "front"]) },
            MenuEntry(label: "Send to back", icon: "ArrowDownToLine", shortcut: model.key("sendToBack")) { model.cmd("restack", ["where": "back"]) },
            .sep,
        ]
        if sel.contains(where: { $0.groupId?.isEmpty == false }) { out.append(MenuEntry(label: "Ungroup", icon: "Ungroup", shortcut: model.key("ungroup")) { model.cmd("ungroup") }) }
        if units > 1 { out.append(MenuEntry(label: "Group", icon: "Group", shortcut: model.key("group")) { model.cmd("group") }) }
        out.append(.sep)
        out.append(MenuEntry(label: "Rotate 90°", icon: "RotateCw", shortcut: model.key("rotate90")) { model.cmd("rotate", ["by": 90.0]) })
        if sel.contains(where: { $0.degrees != 0 }) { out.append(MenuEntry(label: "Reset rotation", icon: "RotateCcw") { model.cmd("rotate") }) }
        out.append(.sep)
        if let one, one.isText, !one.isLine { out.append(MenuEntry(label: "Edit text", icon: "sf:textformat", shortcut: "↵") { model.cmd("editText") }) }
        if sel.contains(where: { !$0.isText }) { out.append(MenuEntry(label: "Copy", icon: "Copy", shortcut: "⌘C") { model.copySelection() }) }
        out.append(MenuEntry(label: "Duplicate", icon: "CopyPlus", shortcut: model.key("duplicate")) { model.cmd("duplicate") })
        if let one, !one.isText {
            out.append(.sep)
            if one.isVideo || one.isFile {
                out.append(MenuEntry(label: "Quick Look", icon: "Eye") { Media.quickLook([one]) })
                out.append(MenuEntry(label: one.isVideo ? "Open video" : "Open file", icon: "ExternalLink") { model.openImage(one) })
            } else {
                out.append(MenuEntry(label: "Open image", icon: "Image") { model.openImage(one) })
            }
            if let s = one.sourceUrl, s.hasPrefix("http"), let url = URL(string: s) {
                out.append(MenuEntry(label: "Open source · \(url.host?.replacingOccurrences(of: "^www\\.", with: "", options: .regularExpression) ?? "that link")", icon: "ExternalLink") { NSWorkspace.shared.open(url) })
            }
        }
        out.append(.sep)
        out.append(MenuEntry(label: "Delete", icon: "Trash2", shortcut: "⌫", danger: true) { model.cmd("delete") })
        return out
    }

    /// A canvas on the home page.
    private static func card(_ m: ContextMenuState, _ model: AppModel) -> [MenuEntry] {
        guard let id = m.projectId, let p = model.projects.first(where: { $0.id == id }) else { return [] }
        let many = model.targets(for: id)
        if many.count > 1 {
            let n = many.count
            return [
                MenuEntry(label: "Duplicate \(n) canvases", icon: "CopyPlus") { many.forEach { model.duplicate(board: $0.id) } },
                MenuEntry(label: "Export \(n) canvases", icon: "Upload") { model.exportCanvases(many.map(\.id)) },
                .sep,
                MenuEntry(label: "Delete \(n) canvases", icon: "Trash2", danger: true) { model.confirmDelete = many },
            ]
        }
        return [
            MenuEntry(label: "Open", icon: "FolderOpen") { model.open(board: id) },
            MenuEntry(label: "Rename", icon: "Pencil") { model.renameId = id },
            MenuEntry(label: "Duplicate", icon: "CopyPlus") { model.duplicate(board: id) },
            MenuEntry(label: "Canvas settings", icon: "SlidersHorizontal", iconOnly: true) { model.editBoard(id) },
            MenuEntry(label: "Export", icon: "Upload", iconOnly: true) { model.exportCanvas(id) },
            MenuEntry(label: "Delete", icon: "Trash2", danger: true, iconOnly: true) { model.confirmDelete = [p] },
        ]
    }

    private static func layer(_ m: ContextMenuState, _ model: AppModel) -> [MenuEntry] {
        let members = model.items.filter { m.layerIds.contains($0.id) }
        let sel = model.selectedItems
        let units = Set(sel.map { $0.groupId?.isEmpty == false ? $0.groupId! : $0.id }).count
        let locked = members.allSatisfy(\.isLocked), hidden = members.allSatisfy(\.isHidden)
        var out: [MenuEntry] = [
            MenuEntry(label: "Rename", icon: "Pencil") { layerMenuRename?() },
            MenuEntry(label: "Zoom to", icon: "Focus") { model.cmd("focus", ["ids": m.layerIds]) },
            .sep,
        ]
        if sel.contains(where: { $0.groupId?.isEmpty == false }) { out.append(MenuEntry(label: "Ungroup", icon: "Ungroup", shortcut: model.key("ungroup")) { model.cmd("ungroup") }) }
        if units > 1 { out.append(MenuEntry(label: "Group", icon: "Group", shortcut: model.key("group")) { model.cmd("group") }) }
        out += [
            MenuEntry(label: locked ? "Unlock" : "Lock", icon: locked ? "LockOpen" : "Lock", shortcut: model.key("lock")) { model.cmd("toggleFlag", ["ids": m.layerIds, "flag": "locked"]) },
            MenuEntry(label: hidden ? "Show" : "Hide", icon: hidden ? "Eye" : "EyeOff", shortcut: model.key("hide")) { model.cmd("toggleFlag", ["ids": m.layerIds, "flag": "hidden"]) },
            .sep,
            MenuEntry(label: "Bring to front", icon: "BringToFront", shortcut: model.key("bringToFront")) { model.cmd("restack", ["where": "front"]) },
            MenuEntry(label: "Send to back", icon: "SendToBack", shortcut: model.key("sendToBack")) { model.cmd("restack", ["where": "back"]) },
            MenuEntry(label: "Duplicate", icon: "CopyPlus", shortcut: model.key("duplicate")) { model.cmd("duplicate") },
            .sep,
            MenuEntry(label: "Delete", icon: "Trash2", shortcut: "⌫", danger: true) { model.cmd("delete") },
        ]
        return out
    }
}
