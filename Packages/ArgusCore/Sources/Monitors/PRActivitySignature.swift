import Foundation

/// A fingerprint of the changes that should bring a hidden PR back: new commits (head SHA), new
/// comments, new review comments, new reviews. Unlike `updated_at` it ignores noise such as CI
/// status, label edits and bot activity that doesn't add a comment.
public enum PRActivitySignature {
    public static let prefix = "v1:"

    public static func make(headSHA: String, comments: Int, reviewComments: Int, reviews: Int) -> String {
        "\(prefix)\(headSHA)|\(comments)|\(reviewComments)|\(reviews)"
    }

    /// Whether `value` was produced by `make` (as opposed to a legacy `updated_at` baseline).
    public static func isSignature(_ value: String) -> Bool { value.hasPrefix(prefix) }
}
