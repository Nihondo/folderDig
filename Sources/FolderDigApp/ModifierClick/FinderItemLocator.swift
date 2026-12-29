// MARK: - FinderItemLocator.swift
// Resolves the Finder folder under a screen point through the Accessibility API.
// Finder's item elements (icon, list and column views, desktop icons) expose `AXURL`
// with the item's file URL, verified on macOS 27.2. Sidebar rows have no URL; they are resolved
// by their name through `FinderSidebarLocations`.

import AppKit
import ApplicationServices

@MainActor
enum FinderItemLocator {
    private static let finderBundleIdentifier = "com.apple.finder"
    /// Upper bound for each AX request; the caller runs inside an event tap callback.
    private static let messagingTimeout: Float = 0.2
    private static let maxAncestorLevels = 12
    private static let desktopSubrole = "AXDesktop"
    /// Verified on macOS 27.2.
    private static let sidebarHeaderIdentifier = "xSidebarHeader"

    /// Roles of elements that represent one item but keep its URL on a descendant.
    private static let itemRowRoles: Set<String> = [kAXRowRole, kAXCellRole]
    /// Roles of views that list a folder's items; hitting them means the background was clicked.
    private static let containerRoles: Set<String> = [
        kAXListRole, kAXOutlineRole, kAXTableRole, kAXGroupRole, kAXScrollAreaRole, kAXBrowserRole,
    ]

    /// The folder or ZIP archive to show for a click at `point` (global, top-left origin), or `nil`
    /// when the click is not on one in Finder or on a Finder folder view's background.
    static func folder(at point: CGPoint) -> URL? {
        let systemWide = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(systemWide, messagingTimeout)

        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(systemWide, Float(point.x), Float(point.y), &hit) == .success,
              let hit
        else { return nil }

        var pid: pid_t = 0
        guard AXUIElementGetPid(hit, &pid) == .success,
              NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == finderBundleIdentifier
        else { return nil }

        return resolveFolder(from: hit)
    }

    /// Finder's process if the window under `point` (global, top-left origin) belongs to Finder; the
    /// desktop does too. Finder need not be the active app.
    static func finderProcess(at point: CGPoint) -> pid_t? {
        guard let pid = WindowOwner.process(at: point),
              NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == finderBundleIdentifier
        else { return nil }
        return pid
    }

    private static func resolveFolder(from hit: AXUIElement) -> URL? {
        var current: AXUIElement? = hit
        for _ in 0..<maxAncestorLevels {
            guard let element = current else { return nil }

            if let url = fileURL(of: element) {
                return FolderLinkResolver.container(for: url)
            }
            let role = string(element, kAXRoleAttribute) ?? ""
            if itemRowRoles.contains(role), let url = firstDescendantURL(of: element, maxDepth: 3) {
                return FolderLinkResolver.container(for: url)
            }
            if role == kAXRowRole, let folder = sidebarFolder(forRow: element) {
                // A row without a URL: the sidebar.
                return folder
            }
            // Before the checks that infer something from the listed items: the desktop also shows
            // volumes, whose common parent is /Volumes.
            if containerRoles.contains(role), isDesktop(element) {
                return FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
            }
            if role == kAXGroupRole, let url = smallGroupItemURL(element) {
                // Icon view: a small group wrapping one item's icon and name.
                return FolderLinkResolver.container(for: url)
            }
            if containerRoles.contains(role) {
                // Column view: the scroll area that holds all columns. Its first items belong to
                // the leftmost column, not to the empty area that was clicked.
                if role == kAXScrollAreaRole,
                   let parent = parent(of: element),
                   string(parent, kAXRoleAttribute) == kAXBrowserRole {
                    return nil
                }
                if let folder = folderListed(by: element) {
                    return folder
                }
                // A list view without items (an empty folder, a preview column) must not fall
                // back to an outer view, which would pick a different folder. Groups are only
                // wrappers, so the search continues above them.
                if role != kAXGroupRole {
                    return nil
                }
            }
            current = parent(of: element)
        }
        return nil
    }

    /// The folder whose items a view lists, inferred from the items' URLs. Requires that the
    /// first items agree on their parent, which rules out the sidebar (mixed locations).
    private static func folderListed(by container: AXUIElement) -> URL? {
        var urls: [URL] = []
        collectURLs(in: container, depth: 0, maxDepth: 5, into: &urls, limit: 8)
        guard let first = urls.first else { return nil }
        let parent = first.deletingLastPathComponent().standardizedFileURL
        let siblings = urls.dropFirst().filter { $0.deletingLastPathComponent().standardizedFileURL == parent }
        guard urls.count == 1 || !siblings.isEmpty else { return nil }
        return folderOrNil(parent)
    }

    /// The folder of a sidebar row, found by the row's name. Rows with the same name are told
    /// apart by their order.
    private static func sidebarFolder(forRow row: AXUIElement) -> URL? {
        guard let outline = parent(of: row),
              string(outline, kAXRoleAttribute) == kAXOutlineRole,
              let name = rowTitle(row)
        else { return nil }
        var occurrence = 0
        for sibling in children(of: outline) {
            if CFEqual(sibling, row) {
                return FinderSidebarLocations.folder(named: name, occurrence: occurrence)
            }
            if let title = rowTitle(sibling),
               FinderSidebarLocations.comparableName(title) == FinderSidebarLocations.comparableName(name) {
                occurrence += 1
            }
        }
        return nil
    }

    /// The text of a sidebar row's first cell, or `nil` for a section header.
    private static func rowTitle(_ row: AXUIElement) -> String? {
        for cell in children(of: row) {
            for child in children(of: cell) where string(child, kAXRoleAttribute) == kAXStaticTextRole {
                guard string(child, kAXIdentifierAttribute) != sidebarHeaderIdentifier else { return nil }
                return string(child, kAXValueAttribute)
            }
        }
        return nil
    }

    private static func smallGroupItemURL(_ group: AXUIElement) -> URL? {
        let children = self.children(of: group)
        guard (1...3).contains(children.count) else { return nil }
        return children.lazy.compactMap(fileURL(of:)).first
    }

    /// The desktop is a group in a scroll area, both with the subrole `AXDesktop` (macOS 27.2). A
    /// scroll area that has no window ancestor counts too, in case the subrole is missing.
    private static func isDesktop(_ element: AXUIElement) -> Bool {
        if string(element, kAXSubroleAttribute) == desktopSubrole { return true }
        guard string(element, kAXRoleAttribute) == kAXScrollAreaRole else { return false }
        var current = parent(of: element)
        while let ancestor = current {
            if string(ancestor, kAXRoleAttribute) == kAXWindowRole {
                return false
            }
            current = parent(of: ancestor)
        }
        return true
    }

    private static func folderOrNil(_ url: URL) -> URL? {
        FolderLinkResolver.isFolder(url.path) ? url : nil
    }

    // MARK: AX helpers

    private static func fileURL(of element: AXUIElement) -> URL? {
        var value: AnyObject?
        guard AXUIElementCopyAttributeValue(element, kAXURLAttribute as CFString, &value) == .success,
              let url = value as? URL, url.isFileURL
        else { return nil }
        return url
    }

    private static func firstDescendantURL(of element: AXUIElement, maxDepth: Int) -> URL? {
        var urls: [URL] = []
        collectURLs(in: element, depth: 0, maxDepth: maxDepth, into: &urls, limit: 1)
        return urls.first
    }

    private static func collectURLs(
        in element: AXUIElement,
        depth: Int,
        maxDepth: Int,
        into urls: inout [URL],
        limit: Int
    ) {
        guard depth < maxDepth, urls.count < limit else { return }
        for child in children(of: element) {
            if let url = fileURL(of: child) {
                urls.append(url)
                if urls.count >= limit { return }
                continue
            }
            collectURLs(in: child, depth: depth + 1, maxDepth: maxDepth, into: &urls, limit: limit)
            if urls.count >= limit { return }
        }
    }

    private static func children(of element: AXUIElement) -> [AXUIElement] {
        var value: AnyObject?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &value) == .success else {
            return []
        }
        return (value as? [AXUIElement]) ?? []
    }

    private static func parent(of element: AXUIElement) -> AXUIElement? {
        var value: AnyObject?
        guard AXUIElementCopyAttributeValue(element, kAXParentAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID()
        else { return nil }
        return (value as! AXUIElement)
    }

    private static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: AnyObject?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }
}
