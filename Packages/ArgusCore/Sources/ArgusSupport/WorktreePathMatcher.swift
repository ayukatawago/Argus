import Foundation

/// Finds which worktree a path belongs to. The caller of `argus web` is usually a shell or agent
/// sitting in a *subdirectory* of its worktree, so an exact match isn't enough; the longest worktree
/// path that is the path itself or one of its ancestors wins (a linked worktree nested inside its
/// main repo's directory must resolve to the linked one). Symlinks are resolved on both sides —
/// `argus web` sends `pwd -P`, while Argus may track the path as written (e.g. `/tmp/x`).
public enum WorktreePathMatcher {
    public static func owner(of path: String, among worktreePaths: some Sequence<String>) -> String? {
        let target = canonical(path)
        var best: (original: String, length: Int)?
        for candidate in worktreePaths {
            let root = canonical(candidate)
            guard target == root || target.hasPrefix(root == "/" ? "/" : root + "/") else { continue }
            if root.count > (best?.length ?? -1) { best = (candidate, root.count) }
        }
        return best?.original
    }

    private static func canonical(_ path: String) -> String {
        URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
    }
}
