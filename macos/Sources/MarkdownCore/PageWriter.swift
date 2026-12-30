import Foundation

/// Writes a whole HTML page in one file.
public enum PageWriter {
    public struct Options: Sendable {
        /// HTML in the text is used as it is. Off, it is shown as text.
        public var usesHTML = false
        /// Pictures from the web are loaded when somebody opens the page.
        public var loadsWeb = false
        /// How much all pictures together may take. Each mention writes its picture again; the rest are only named.
        var mostPictures = 400_000_000
        public init() {}
    }

    /// The title from the settings at the top, else the first heading, else the name of the file.
    public static func title(_ text: [UInt16], _ paper: Paper, else name: String) -> String {
        if let b = paper.tops.first?.blocks.first, b.kind == .settings {
            for p in b.pieces {
                let l = String(decoding: text[paper.starts[0] + p.start..<paper.starts[0] + p.end], as: UTF16.self)
                guard l.lowercased().hasPrefix("title:") else { continue }
                var t = l.dropFirst(6).trimmingCharacters(in: .whitespaces)
                if t.count > 1, let q = t.first, q == "\"" || q == "'", t.last == q { t = String(t.dropFirst().dropLast()) }
                if !t.isEmpty { return String(t.prefix(500)) }
            }
        }
        for t in paper.tops.prefix(200) { if let h = t.facts.headings.first, !h.text.isEmpty { return String(h.text.prefix(500)) } }
        return name
    }

    public static func write(_ text: [UInt16], _ paper: Paper, _ style: PageStyle, title: String, _ options: Options, picture: (String) -> Pictures.File?) -> String {
        var o = HTMLWriter.Options()
        o.isRich = true; o.usesHTML = options.usesHTML; o.loadsWeb = options.loadsWeb
        var known: [String: String?] = [:], left = options.mostPictures
        func fits(_ s: String?) -> String? { guard let s, s.utf8.count <= left else { return nil }; left -= s.utf8.count; return s }
        let body = HTMLWriter.write(text, paper, o) { a in
            if let k = known[a] { return fits(k) }
            let s = picture(a).map { "data:\($0.mime);base64,\($0.data.base64EncodedString())" }
            known[a] = .some(s)
            return fits(s)
        }
        // With HTML of the user's own the page may hold anything the user wants; otherwise it can load and run nothing
        let rule = options.usesHTML ? "" : "<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; img-src data:\(options.loadsWeb ? " https: http:" : ""); style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'\">\n"
        return "<!DOCTYPE html>\n<html>\n<head>\n<meta charset=\"utf-8\">\n\(rule)<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">\n<meta name=\"referrer\" content=\"no-referrer\">\n<title>\(HTMLWriter.escaped(title))</title>\n<style>\n\(css(style))</style>\n</head>\n<body>\n<main>\n\(body)</main>\n</body>\n</html>\n"
    }

    static func css(_ s: PageStyle) -> String {
        func hex(_ v: UInt32) -> String { let t = String(v, radix: 16); return "#" + String(repeating: "0", count: 6 - t.count) + t }
        func inks(_ dark: Bool) -> String {
            let i = s.ink(dark), k: [(String, CodeColours.Kind)] = [("word", .word), ("text", .text), ("number", .number), ("remark", .remark), ("name", .name), ("added", .added), ("removed", .removed)]
            return "--paper:\(hex(i.paper));--ink:\(hex(i.text));--soft:\(hex(i.soft));--accent:\(hex(i.accent));--box:\(hex(i.box));--line:\(hex(i.line));--strong:\(hex(i.strong));" + k.map { "--c-\($0.0):\(hex($0.1.ink(dark)));" }.joined()
        }
        func n(_ d: Double) -> String { let t = (d * 100).rounded() / 100; return t == t.rounded() ? String(Int(t)) : String(t) }
        return """
        :root{color-scheme:light dark;\(inks(false))}
        @media (prefers-color-scheme:dark){:root{\(inks(true))}}
        *{box-sizing:border-box}
        body{margin:0;background:var(--paper);color:var(--ink);font:\(n(s.size + 1))px/\(n(s.line)) \(s.css);overflow-wrap:break-word}
        main{max-width:\(n(s.measure))em;margin:0 auto;padding:3.5em 1.5em 5em}
        p,ul,ol,blockquote,pre,table,section{margin:0 0 \(n(s.gap))em}
        \(s.isJustified ? "p{text-align:justify;hyphens:auto}\n" : "")h1,h2,h3,h4,h5,h6{font-family:\(s.cssHeads);color:var(--strong);line-height:1.25;margin:1.6em 0 .5em}
        \((1...6).map { "h\($0){font-size:\(n(s.scale[$0 - 1]))em}" }.joined(separator: "\n"))
        h6{color:var(--soft)}
        main>:first-child{margin-top:0}
        \(s.isCentred ? "h1{text-align:center}\n" : "")\(s.hasRules ? "h1,h2{border-bottom:1px solid var(--line);padding-bottom:.25em}\n" : "")a{color:var(--accent);text-decoration-thickness:1px;text-underline-offset:.15em}
        ul,ol{padding-left:1.7em}
        li{margin:.2em 0}
        li>p{margin:.5em 0}
        ul.tasks>li:has(>input){list-style:none;margin-left:-1.4em}
        input{accent-color:var(--accent);margin:0 .4em 0 0}
        blockquote{border-left:3px solid var(--line);padding-left:1em;color:var(--soft)}
        blockquote>:last-child{margin-bottom:0}
        code{font:.88em ui-monospace,SFMono-Regular,Menlo,Consolas,monospace;background:var(--box);border-radius:4px;padding:.1em .3em}
        pre{background:var(--box);border-radius:8px;padding:.8em 1em;overflow-x:auto;line-height:1.45}
        pre code{background:none;padding:0}
        pre.html,.missing{color:var(--soft)}
        \(["word", "text", "number", "remark", "name", "added", "removed"].map { "code .\($0){color:var(--c-\($0))}" }.joined(separator: "\n"))
        table{border-collapse:collapse;display:block;overflow-x:auto;max-width:100%}
        th,td{border:1px solid var(--line);padding:.4em .75em;text-align:left}
        th{background:var(--box);color:var(--strong)}
        [align=center]{text-align:center}
        [align=right]{text-align:right}
        hr{border:0;border-top:1px solid var(--line);margin:2em 0}
        img{max-width:100%;height:auto}
        .footnotes{border-top:1px solid var(--line);margin-top:2.5em;padding-top:1em;font-size:.88em}
        .back{text-decoration:none}
        @media print{main{max-width:none;padding:0}pre,tr,img{break-inside:avoid}h1,h2,h3,h4,h5,h6{break-after:avoid}}

        """
    }
}
