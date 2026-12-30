import CoreGraphics
import Foundation
import ImageIO

/// Pictures in a text. Only from places the user has chosen, and never from the web.
public enum Pictures {
    public static let mostBytes = 50_000_000, mostPixels = 100_000_000

    /// Where pictures may be taken from without asking.
    public struct Rules: Sendable, Equatable {
        public var file, folder: URL?
        /// Paths the user said yes to.
        public var allowed: Set<String>
        var home = FileManager.default.homeDirectoryForCurrentUser
        public init(file: URL?, folder: URL?, allowed: Set<String> = []) { self.file = file; self.folder = folder; self.allowed = allowed }
    }
    public enum Place: Equatable, Sendable { case web, file(URL), outside(URL), nowhere }

    /// Asks the disk, so it may take long on a server: not for the main thread.
    public static func place(_ address: String, _ rules: Rules) -> Place {
        if Links.isWeb(address) { return .web }
        var path = address
        if Links.scheme(address) == "file" { guard let u = URL(string: address), u.host() == nil || u.host() == "" || u.host() == "localhost" else { return .nowhere }; path = u.path } else if Links.scheme(address) != nil { return .nowhere }
        if let k = path.firstIndex(where: { $0 == "?" || $0 == "#" }) { path = String(path[..<k]) }
        guard let u = Links.place(path, from: rules.file) else { return .nowhere }
        // Links in the file system must not lead out of the folder
        let real = u.resolvingSymlinksInPath()
        guard Links.place(real.path, from: nil) != nil else { return .nowhere }
        if rules.allowed.contains(u.path) { return .file(real) }
        for f in [rules.file?.deletingLastPathComponent(), rules.folder] {
            guard let r = f?.resolvingSymlinksInPath().standardizedFileURL.path else { continue }
            // A file in the home folder, or above it, does not open everything below, only what lies right beside it
            let home = rules.home.resolvingSymlinksInPath().standardizedFileURL.path
            if r == "/" || r == "/Volumes" || home == r || home.hasPrefix(r + "/") { if real.deletingLastPathComponent().path == r { return .file(real) } } else if real.path.hasPrefix(r + "/") { return .file(real) }
        }
        return .outside(u)
    }

    /// Many pictures together must not fill the memory either.
    public final class Budget: @unchecked Sendable {
        private let lock = NSLock()
        private var left: Int
        public init(_ bytes: Int = 600_000_000) { left = bytes }
        /// Gives back what was taken when it does not fit.
        public func take(_ bytes: Int) throws(Trouble) {
            let fits = lock.withLock { () -> Bool in left -= bytes; if left < 0 { left += bytes; return false }; return true }
            guard fits else { throw .refused("There are too many large pictures.") }
        }
    }

    public struct Loaded: @unchecked Sendable {
        public let image: CGImage
        /// In points.
        public let size: CGSize
        public var bytes: Int { image.bytesPerRow * image.height }
    }
    private static let kinds: Set<String> = ["public.png", "public.jpeg", "com.compuserve.gif", "public.tiff", "com.microsoft.bmp", "public.heic", "public.heif", "org.webmproject.webp"]

    /// The bytes, when it is a picture we know and not too large.
    static func source(_ url: URL) throws(Trouble) -> (CGImageSource, Data, kind: String, width: Int, height: Int, dpi: Double, turn: Int) {
        guard let v = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]) else { throw .refused("The picture is not there.") }
        guard v.isRegularFile == true else { throw .refused("This is not a file.") }
        guard v.fileSize ?? 0 <= mostBytes else { throw .refused("The picture is larger than 50 MB.") }
        guard let d = try? Data(contentsOf: url), d.count <= mostBytes else { throw .refused("The picture cannot be read.") }
        guard let s = CGImageSourceCreateWithData(d as CFData, [kCGImageSourceShouldCache: false] as CFDictionary), let k = CGImageSourceGetType(s) as String?, kinds.contains(k), let p = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any], let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int, w > 0, h > 0 else { throw .refused("This is not a picture Novrin Markdown can show.") }
        guard w <= mostPixels, h <= mostPixels, w.multipliedReportingOverflow(by: h).partialValue <= mostPixels, !w.multipliedReportingOverflow(by: h).overflow else { throw .refused("The picture has more than 100 million pixels.") }
        let turn = p[kCGImagePropertyOrientation] as? Int ?? 1
        return (s, d, k, turn > 4 ? h : w, turn > 4 ? w : h, p[kCGImagePropertyDPIWidth] as? Double ?? 72, turn)
    }
    /// One pixel is one point, but pictures of a sharp screen are half as large.
    private static func points(_ w: Int, _ h: Int, _ dpi: Double) -> CGSize { let f = dpi >= 143 && dpi <= 145 ? 0.5 : 1; return CGSize(width: Double(w) * f, height: Double(h) * f) }

    /// Reads a picture no larger than it is needed.
    public static func load(_ url: URL, most: Int = 1_800) throws(Trouble) -> Loaded {
        let s = try source(url)
        guard let i = CGImageSourceCreateThumbnailAtIndex(s.0, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: min(most, max(s.width, s.height))] as CFDictionary) else { throw .refused("The picture is damaged.") }
        return Loaded(image: i, size: points(s.width, s.height, s.dpi))
    }

    public struct File: Sendable { public var data: Data; public var ending, mime: String; public var size: CGSize }
    /// For exports: the file as it is, or as PNG where others may not know its kind.
    public static func export(_ url: URL) throws(Trouble) -> File {
        let s = try source(url), size = points(s.width, s.height, s.dpi)
        // A turned picture is turned for good: Word does not look at the mark
        if s.turn == 1 {
            if s.kind == "public.png" { return File(data: s.1, ending: "png", mime: "image/png", size: size) }
            if s.kind == "public.jpeg" { return File(data: s.1, ending: "jpeg", mime: "image/jpeg", size: size) }
            if s.kind == "com.compuserve.gif" { return File(data: s.1, ending: "gif", mime: "image/gif", size: size) }
        }
        let image = try load(url, most: 6_000).image, out = NSMutableData(), isPhoto = s.kind == "public.jpeg" || s.kind.hasPrefix("public.hei")
        guard let d = CGImageDestinationCreateWithData(out, (isPhoto ? "public.jpeg" : "public.png") as CFString, 1, nil) else { throw .refused("The picture cannot be written.") }
        CGImageDestinationAddImage(d, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        guard CGImageDestinationFinalize(d) else { throw .refused("The picture cannot be written.") }
        return File(data: out as Data, ending: isPhoto ? "jpeg" : "png", mime: isPhoto ? "image/jpeg" : "image/png", size: size)
    }
}
