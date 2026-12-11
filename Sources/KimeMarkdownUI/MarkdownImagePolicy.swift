import Foundation

/// Controls which resolved destinations Markdown can request before consulting a cache or loader.
/// Use `.disabled` for untrusted content. App-provided request modifiers and redirects are trusted.
public enum MarkdownImagePolicy: Sendable, Equatable {
    case disabled
    case https
    /// Exact HTTPS hosts, without subdomain matching.
    case httpsHosts(Set<String>)
    /// Explicit opt-in for custom loaders or trusted local documents.
    case schemes(Set<String>)

    func allows(url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        switch self {
        case .disabled: return false
        case .https: return scheme == "https" && url.host?.isEmpty == false
        case .httpsHosts(let hosts):
            guard scheme == "https", let host = url.host, !host.isEmpty else { return false }
            return hosts.contains { $0.lowercased() == host.lowercased() }
        case .schemes(let schemes):
            return schemes.contains { $0.lowercased() == scheme }
        }
    }
}
