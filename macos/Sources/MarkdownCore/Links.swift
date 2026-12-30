import Foundation

/// Where an address in a text leads.
public enum Links {
    public enum Goal: Equatable, Sendable {
        /// A heading of the same document.
        case heading(String)
        /// A web or mail address, written out in signs that cannot look like others.
        case web(URL, shown: String)
        /// A file, with a heading in it.
        case file(URL, heading: String?)
        /// Not followed, and why.
        case refused(String)
    }

    /// `http:` as in `http://…`, in small letters. nil for a path.
    public static func scheme(_ a: String) -> String? {
        // Browsers leave these out before they look
        let s = a.unicodeScalars.filter { $0.value > 32 && $0.value != 127 }
        guard let k = s.firstIndex(of: ":"), let f = s.first, f.isASCII, f.properties.isAlphabetic else { return nil }
        let name = s[..<k]
        guard name.allSatisfy({ $0.isASCII && ($0.properties.isAlphabetic || $0.properties.numericType != nil || "+-.".unicodeScalars.contains($0)) }) else { return nil }
        return String(String.UnicodeScalarView(name)).lowercased()
    }
    public static func isWeb(_ a: String) -> Bool { let s = scheme(a); return s == "http" || s == "https" || a.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("//") || a.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("\\\\") }
    /// May stand as a link in an exported page.
    public static func isHarmless(_ a: String) -> Bool { let s = scheme(a); return s == nil || s == "http" || s == "https" || s == "mailto" }

    public static func goal(_ address: String, from file: URL?) -> Goal {
        let a = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if a.isEmpty { return .refused("The link has no address.") }
        if a.hasPrefix("#") { return .heading(String(a.dropFirst()).removingPercentEncoding ?? String(a.dropFirst())) }
        if isWeb(a) || scheme(a) == "mailto" {
            guard !a.hasPrefix("//"), !a.hasPrefix("\\"), let u = URL(string: a) ?? URL(string: escaped(a)), var c = URLComponents(url: u, resolvingAgainstBaseURL: false) else { return .refused("This is not an address the browser would understand: \(a.prefix(300))") }
            if scheme(a) == "mailto" { return .web(u, shown: u.absoluteString) }
            guard let host = c.encodedHost, !host.isEmpty else { return .refused("The address names no computer: \(a.prefix(300))") }
            // Names with foreign letters are shown as xn--…, so that nothing can look like something else
            c.encodedHost = host
            guard let clean = c.url else { return .refused("This is not an address the browser would understand: \(a.prefix(300))") }
            return .web(clean, shown: clean.absoluteString)
        }
        if let s = scheme(a) { return .refused("Links that begin with “\(s.prefix(40)):” are not followed.") }
        let cut = a.firstIndex(of: "#"), path = String(cut.map { a[..<$0] } ?? a[...]), heading = cut.map { String(a[a.index(after: $0)...]) }.map { $0.removingPercentEncoding ?? $0 }
        guard let u = place(path, from: file) else { return .refused(file == nil && !path.hasPrefix("/") ? "Save this text first. Only then is it clear where “\(path.prefix(200))” lies." : "This place is not on this Mac: \(path.prefix(200))") }
        return .file(u, heading: heading?.isEmpty == true ? nil : heading)
    }
    private static func escaped(_ a: String) -> String { HTMLWriter.address(a).replacingOccurrences(of: "&amp;", with: "&") }

    /// The file a path in a text means. nil for places that macOS would look for in the network.
    public static func place(_ path: String, from file: URL?) -> URL? {
        let p = path.removingPercentEncoding ?? path
        guard !p.isEmpty, !p.utf8.contains(0) else { return nil }
        let full: String
        if p.hasPrefix("/") { full = p } else {
            guard let file else { return nil }
            full = file.deletingLastPathComponent().path + "/" + p
        }
        let u = URL(fileURLWithPath: full).standardizedFileURL
        // Just looking there would make macOS ask a server
        for n in ["/net", "/home", "/Network", "/System/Volumes/Data/net", "/System/Volumes/Data/home"] where u.path.lowercased() == n.lowercased() || u.path.lowercased().hasPrefix(n.lowercased() + "/") { return nil }
        return u
    }
}
