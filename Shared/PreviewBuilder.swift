import Foundation

struct PreviewResource {
    let key: String
    let data: Data
    let mimeType: String
}

struct PreviewOutput {
    let html: String
    let resources: [PreviewResource]
    let chaptersShown: Int
    let chaptersTotal: Int
}

/// Turns an EpubBook into one self-contained HTML page (cover + metadata + contents + text).
final class PreviewBuilder {
    let book: EpubBook
    /// Prefix used to reference resources from the HTML: "cid:" for Quick Look attachments.
    let resourcePrefix: String
    var maxHTMLBytes = 8_000_000
    var maxResourceBytes = 60_000_000

    private var resources: [PreviewResource] = []
    private var resourceKeys: [String: String] = [:]   // path -> key
    private var resourceBytes = 0
    private var chapterIds: [String: String] = [:]     // spine path -> anchor id

    init(book: EpubBook, resourcePrefix: String = "cid:") {
        self.book = book
        self.resourcePrefix = resourcePrefix
    }

    func build() -> PreviewOutput {
        let docs = book.spine.filter(\.isHTML)
        for (i, d) in docs.enumerated() where chapterIds[d.path] == nil { chapterIds[d.path] = "epub-ch-\(i)" }

        var body = header()
        body += tocHTML()

        var shown = 0
        var size = body.utf8.count
        var truncated = false
        for (i, doc) in docs.enumerated() {
            guard let data = book.container.data(for: doc.path) else { continue }
            let raw = HTMLText.decode(data)
            if i < 2, isCoverPage(raw, path: doc.path) { shown += 1; continue }
            let content = rewrite(bodyOf(raw), base: doc.path)
            let section = "<section class=\"chapter\" id=\"\(chapterIds[doc.path] ?? "")\">\n\(content)\n</section>\n"
            if size + section.utf8.count > maxHTMLBytes && shown > 0 { truncated = true; break }
            body += section
            size += section.utf8.count
            shown += 1
        }
        if truncated {
            body += "<p class=\"notice\">Náhľad je skrátený – zobrazených \(shown) z \(docs.count) častí knihy.</p>"
        }
        if docs.isEmpty {
            body += "<p class=\"notice\">Kniha neobsahuje čitateľný text.</p>"
        }

        let lang = book.language.isEmpty ? "" : " lang=\"\(HTMLText.escape(book.language))\""
        let html = """
        <!DOCTYPE html>
        <html\(lang)><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(HTMLText.escape(book.title))</title>
        <style>\(Self.css)</style></head>
        <body><div class="wrap">
        \(body)
        </div></body></html>
        """
        return PreviewOutput(html: html, resources: resources, chaptersShown: shown, chaptersTotal: docs.count)
    }

    // MARK: Header

    private func header() -> String {
        var h = "<header class=\"book\">"
        if let cover = book.coverPath, let ref = resource(for: cover) {
            h += "<img class=\"cover\" src=\"\(ref)\" alt=\"\">"
        }
        h += "<div class=\"info\">"
        let title = book.title.isEmpty ? "Bez názvu" : book.title
        h += "<h1 class=\"title\">\(HTMLText.escape(title))</h1>"
        if !book.creators.isEmpty {
            h += "<p class=\"authors\">\(HTMLText.escape(book.creators.joined(separator: ", ")))</p>"
        }
        var rows: [(String, String)] = []
        if !book.series.isEmpty { rows.append(("Séria", book.series)) }
        if !book.publisher.isEmpty { rows.append(("Vydavateľ", book.publisher)) }
        if !book.date.isEmpty, !book.date.hasPrefix("0101") { rows.append(("Dátum", book.date)) }
        if !book.language.isEmpty { rows.append(("Jazyk", Self.languageName(book.language))) }
        if !book.subjects.isEmpty { rows.append(("Témy", book.subjects.prefix(6).joined(separator: ", "))) }
        if !book.isbn.isEmpty { rows.append(("ISBN", book.isbn)) }
        let parts = book.spine.filter(\.isHTML).count
        rows.append(("Formát", "EPUB \(book.version) · \(parts) častí"))
        h += "<dl class=\"meta\">"
        for (k, v) in rows { h += "<dt>\(k)</dt><dd>\(HTMLText.escape(v))</dd>" }
        h += "</dl>"
        let desc = HTMLText.plain(HTMLText.unescape(book.bookDescription))
        if !desc.isEmpty { h += "<p class=\"desc\">\(HTMLText.escape(desc))</p>" }
        h += "</div></header>"
        return h
    }

    private func tocHTML() -> String {
        let entries = book.toc.filter { !$0.title.isEmpty }
        guard entries.count > 1 else { return "" }
        var h = "<details class=\"toc\"><summary>Obsah (\(entries.count))</summary><ul>"
        for e in entries.prefix(400) {
            let target = anchor(path: e.path, fragment: e.fragment)
            let pad = min(e.depth, 4)
            h += "<li style=\"padding-left:\(Double(pad) * 1.2)em\"><a href=\"\(target)\">\(HTMLText.escape(e.title))</a></li>"
        }
        h += "</ul></details>"
        return h
    }

    private func anchor(path: String, fragment: String?) -> String {
        if let f = fragment { return "#" + HTMLText.escape(f) }
        if let id = chapterIds[path] { return "#" + id }
        return "#"
    }

    // MARK: Chapters

    private static let bodyRe = try! NSRegularExpression(pattern: #"<body\b[^>]*>([\s\S]*)</body\s*>"#, options: [.caseInsensitive])
    private static let stripRe = try! NSRegularExpression(
        pattern: #"<script\b[\s\S]*?</script\s*>|<style\b[\s\S]*?</style\s*>|<link\b[^>]*>|<meta\b[^>]*>|<\?xml[^>]*\?>|<!--[\s\S]*?-->"#,
        options: [.caseInsensitive])
    private static let selfClosingRe = try! NSRegularExpression(pattern: #"<([a-zA-Z][\w:-]*)(\s[^<>]*?)?\s*/>"#)
    private static let attrRe = try! NSRegularExpression(
        pattern: #"(\s)(src|href|xlink:href|poster|on\w+)(\s*=\s*)("([^"]*)"|'([^']*)')"#, options: [.caseInsensitive])
    private static let voidTags: Set<String> = ["area", "base", "br", "col", "embed", "hr", "img", "input",
                                                "link", "meta", "param", "source", "track", "wbr"]

    private func bodyOf(_ html: String) -> String {
        let ns = html as NSString
        if let m = Self.bodyRe.firstMatch(in: html, range: NSRange(location: 0, length: ns.length)) {
            return ns.substring(with: m.range(at: 1))
        }
        return html.replacingOccurrences(of: #"<head\b[\s\S]*?</head\s*>"#, with: "", options: [.regularExpression, .caseInsensitive])
    }

    private func isCoverPage(_ html: String, path: String) -> Bool {
        let text = HTMLText.plain(bodyOf(html).replacingOccurrences(
            of: #"<(script|style)\b[\s\S]*?</\1>"#, with: "", options: [.regularExpression, .caseInsensitive]))
        guard text.count < 120 else { return false }
        let lower = html.lowercased()
        let mentionsCover = path.lowercased().contains("cover") || lower.contains("cover")
        let imageCount = lower.components(separatedBy: "<img").count - 1 + lower.components(separatedBy: "<image").count - 1
        if let cover = book.coverPath, lower.contains((cover as NSString).lastPathComponent.lowercased()) { return true }
        return mentionsCover && imageCount == 1
    }

    private func rewrite(_ html: String, base: String) -> String {
        var s = replace(Self.stripRe, in: html) { _, _ in "" }

        // XHTML self-closing non-void tags (<div/>, <a id="x"/>) would swallow content in HTML.
        s = replace(Self.selfClosingRe, in: s) { m, ns in
            let tag = ns.substring(with: m.range(at: 1))
            let attrs = m.range(at: 2).location != NSNotFound ? ns.substring(with: m.range(at: 2)) : ""
            if Self.voidTags.contains(tag.lowercased()) { return "<\(tag)\(attrs)>" }
            return "<\(tag)\(attrs)></\(tag)>"
        }

        s = replace(Self.attrRe, in: s) { m, ns in
            let space = ns.substring(with: m.range(at: 1))
            let name = ns.substring(with: m.range(at: 2))
            let eq = ns.substring(with: m.range(at: 3))
            let lname = name.lowercased()
            if lname.hasPrefix("on") { return space }   // drop event handlers
            let valueRange = m.range(at: 5).location != NSNotFound ? m.range(at: 5) : m.range(at: 6)
            let value = HTMLText.unescape(ns.substring(with: valueRange)).trimmingCharacters(in: .whitespaces)
            let new = self.rewriteURL(value, attribute: lname, base: base)
            return "\(space)\(name)\(eq)\"\(HTMLText.escape(new))\""
        }
        return s
    }

    private func rewriteURL(_ value: String, attribute: String, base: String) -> String {
        if value.isEmpty || value.hasPrefix("#") || value.hasPrefix("data:") { return value }
        if EpubPath.hasScheme(value) { return value }
        let (p, frag) = EpubPath.split(value)
        let path = p.isEmpty ? base : EpubPath.resolve(p, relativeTo: base)
        if attribute == "href", chapterIds[path] != nil || book.manifestByPath[path]?.isHTML == true {
            return anchor(path: path, fragment: frag)
        }
        if let ref = resource(for: path) { return ref }
        return attribute == "href" ? "#" : ""
    }

    // MARK: Resources

    private func resource(for path: String) -> String? {
        if let key = resourceKeys[path] { return resourcePrefix + key }
        let mime = book.manifestByPath[path]?.mediaType ?? Self.mimeType(for: path)
        guard mime.hasPrefix("image/") || mime.hasPrefix("audio/") || mime.hasPrefix("video/") else { return nil }
        guard let data = book.container.data(for: path), resourceBytes + data.count <= maxResourceBytes else { return nil }
        let ext = (path as NSString).pathExtension.lowercased()
        let key = "r\(resources.count)" + (ext.isEmpty ? "" : ".\(ext)")
        resources.append(PreviewResource(key: key, data: data, mimeType: mime))
        resourceKeys[path] = key
        resourceBytes += data.count
        return resourcePrefix + key
    }

    static func mimeType(for path: String) -> String {
        switch (path as NSString).pathExtension.lowercased() {
        case "jpg", "jpeg": return "image/jpeg"
        case "png": return "image/png"
        case "gif": return "image/gif"
        case "webp": return "image/webp"
        case "svg": return "image/svg+xml"
        case "mp3": return "audio/mpeg"
        case "m4a", "mp4": return "audio/mp4"
        default: return "application/octet-stream"
        }
    }

    static func languageName(_ code: String) -> String {
        let id = code.replacingOccurrences(of: "_", with: "-")
        let name = Locale(identifier: "sk").localizedString(forIdentifier: id)
        return name.map { "\($0) (\(code))" } ?? code
    }

    private func replace(_ re: NSRegularExpression, in s: String,
                         with f: (NSTextCheckingResult, NSString) -> String) -> String {
        let ns = s as NSString
        let matches = re.matches(in: s, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return s }
        var out = ""
        out.reserveCapacity(s.utf16.count)
        var last = 0
        for m in matches {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            out += f(m, ns)
            last = m.range.location + m.range.length
        }
        out += ns.substring(from: last)
        return out
    }

    // MARK: Style

    static let css = """
    :root { color-scheme: light dark; --fg:#1d1d1f; --bg:#fbfaf7; --muted:#6e6e73; --line:#dedbd3; --accent:#0a5cc2; }
    @media (prefers-color-scheme: dark) { :root { --fg:#e6e4df; --bg:#1c1c1e; --muted:#9a9aa0; --line:#3a3a3c; --accent:#6aa8ff; } }
    html { background: var(--bg); color: var(--fg); }
    body { margin: 0; font: 18px/1.6 "Iowan Old Style", "Palatino", Georgia, serif; -webkit-font-smoothing: antialiased; }
    .wrap { max-width: 40em; margin: 0 auto; padding: 36px 32px 96px; }
    header.book { display: flex; gap: 28px; align-items: flex-start; font-family: -apple-system, system-ui, sans-serif;
      padding-bottom: 28px; margin-bottom: 24px; border-bottom: 1px solid var(--line); }
    header .cover { flex: none; width: 190px; height: auto; max-height: 300px; object-fit: contain; border-radius: 3px;
      box-shadow: 0 6px 22px rgba(0,0,0,.28); }
    header .info { min-width: 0; }
    h1.title { font-size: 27px; line-height: 1.2; margin: 2px 0 6px; font-weight: 700; }
    .authors { font-size: 17px; color: var(--muted); margin: 0 0 16px; }
    dl.meta { display: grid; grid-template-columns: auto 1fr; gap: 3px 14px; font-size: 13px; margin: 0; }
    dl.meta dt { color: var(--muted); } dl.meta dd { margin: 0; overflow-wrap: anywhere; }
    .desc { font-size: 14px; line-height: 1.5; margin: 16px 0 0; color: var(--fg); opacity: .9;
      display: -webkit-box; -webkit-line-clamp: 9; -webkit-box-orient: vertical; overflow: hidden; }
    details.toc { font: 14px/1.5 -apple-system, system-ui, sans-serif; margin: 0 0 28px; padding: 10px 14px;
      border: 1px solid var(--line); border-radius: 8px; }
    details.toc summary { cursor: pointer; font-weight: 600; }
    details.toc ul { list-style: none; margin: 8px 0 0; padding: 0; max-height: 50vh; overflow: auto; }
    details.toc li { margin: 2px 0; }
    a { color: var(--accent); text-decoration: none; }
    .chapter { padding: 4px 0 28px; border-bottom: 1px solid var(--line); margin-bottom: 24px; overflow-wrap: break-word; }
    .chapter * { color: inherit !important; background-color: transparent !important; max-width: 100%; }
    .chapter a, .chapter a * { color: var(--accent) !important; }
    .chapter img, .chapter svg, .chapter video { max-width: 100%; height: auto; }
    .chapter svg { max-height: 80vh; }
    .chapter h1, .chapter h2, .chapter h3 { line-height: 1.25; }
    .chapter table { border-collapse: collapse; }
    .chapter td, .chapter th { border: 1px solid var(--line); padding: 2px 6px; }
    .notice { font: 14px -apple-system, system-ui, sans-serif; color: var(--muted); text-align: center; }
    @media (max-width: 560px) { header.book { flex-direction: column; } .wrap { padding: 20px 18px 60px; } }
    """
}
