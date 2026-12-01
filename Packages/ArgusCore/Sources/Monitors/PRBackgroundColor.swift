import ArgusSupport
import Foundation

/// A user-chosen row tint for one pull request. The absence of an entry means "default" (the
/// untinted row), so there is deliberately no `.none` case.
public enum PRBackgroundColor: String, Codable, CaseIterable, Sendable {
    case red, orange, yellow, green, blue, purple, pink
}

/// pr-colors.json read/write against an injectable URL, plus the pure prune rule, so persistence
/// is testable without touching `~/Library/Application Support/argus/pr-colors.json`.
public enum PRBackgroundColorFile {
    private struct Payload: Codable {
        let colors: [String: String]
    }

    /// Loads PR id → color at `url`. A missing/corrupt file yields empty; unknown color names are skipped.
    public static func load(from url: URL) -> [Int: PRBackgroundColor] {
        guard let data = try? Data(contentsOf: url) else { return [:] }
        guard let payload = try? JSONDecoder().decode(Payload.self, from: data) else {
            CorruptFileBackup.preserve(url)
            return [:]
        }
        var result: [Int: PRBackgroundColor] = [:]
        for (key, name) in payload.colors {
            if let id = Int(key), let color = PRBackgroundColor(rawValue: name) { result[id] = color }
        }
        return result
    }

    /// Best-effort write, creating intermediate directories.
    public static func save(_ colors: [Int: PRBackgroundColor], to url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let named = Dictionary(uniqueKeysWithValues: colors.map { (String($0.key), $0.value.rawValue) })
        let payload = Payload(colors: named)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? encoder.encode(payload).write(to: url, options: .atomic)
    }

    /// Drops colors for PRs no longer present (merged/closed), so the file can't grow forever.
    public static func pruned(_ colors: [Int: PRBackgroundColor], keeping ids: Set<Int>) -> [Int: PRBackgroundColor] {
        colors.filter { ids.contains($0.key) }
    }
}
