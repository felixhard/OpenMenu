import Foundation

/// The last check before anything is removed. The cleaner only ever acts on paths
/// from its own list, so this is a backstop against a symlink or a bad path.
enum CleanupSafety {
    /// User folders that are never removed, even if a path somehow resolves to one.
    private static let protectedFolders: Set<String> = [
        "Applications", "Desktop", "Documents", "Downloads", "Library", "Movies",
        "Music", "Pictures", "Public", ".ssh",
    ]

    /// Whether `item` is strictly inside `home`, after resolving symlinks in its
    /// parent folders, and isn't one of the top-level user folders.
    /// The last path component stays unresolved: removing a symlink only removes
    /// the link, so a link inside a cache pointing elsewhere is safe to clear.
    static func allows(_ item: URL, home: URL) -> Bool {
        let homePath = home.resolvingSymlinksInPath().standardizedFileURL.path
        let parent = item.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path
        let path = parent == "/" ? "/" + item.lastPathComponent : parent + "/" + item.lastPathComponent
        guard path.hasPrefix(homePath + "/") else { return false }

        let relative = path.dropFirst(homePath.count + 1)
        let components = relative.split(separator: "/")
        if components.contains("..") { return false }
        if components.count == 1, protectedFolders.contains(String(relative)) { return false }
        return true
    }
}

/// A snapshot of what running processes are using, so a clean can leave those alone.
///
/// `lsof` catches open files and working directories. It misses scripts that were
/// read once and closed (a Node server running out of an npx cache, for example), so
/// command lines are checked as well.
struct OpenFiles {
    private var paths: Set<String> = []
    private var commandLines = ""

    /// Nil when the check can't run. Callers must not remove anything in that case.
    static func current() -> OpenFiles? {
        guard let lsof = Shell.run("/usr/sbin/lsof", ["-nP", "-Fn", "-u", "\(getuid())"], timeout: 30),
              !lsof.output.isEmpty,
              let ps = Shell.run("/bin/ps", ["-axwwo", "command="], timeout: 10)
        else { return nil }
        return OpenFiles(lsofOutput: lsof.output, commandLines: ps.output)
    }

    init(lsofOutput: String, commandLines: String) {
        self.commandLines = commandLines.replacingOccurrences(of: "/private/", with: "/")
        for line in lsofOutput.split(separator: "\n") where line.hasPrefix("n/") {
            var path = Substring(Self.normalized(String(line.dropFirst())))
            // Every ancestor counts: a file open deep inside a folder means the folder is in use.
            while path.count > 1, paths.insert(String(path)).inserted {
                guard let slash = path.lastIndex(of: "/"), slash != path.startIndex else { break }
                path = path[..<slash]
            }
        }
    }

    func isInUse(_ item: URL) -> Bool {
        let path = Self.normalized(item.path)
        return paths.contains(path) || commandLines.contains(path)
    }

    /// `/private/var` and `/var` are the same place, and tools disagree on which to print.
    private static func normalized(_ path: String) -> String {
        path.hasPrefix("/private/") ? String(path.dropFirst("/private".count)) : path
    }
}
