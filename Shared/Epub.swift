import Foundation

// MARK: - Tiny XML tree (for container.xml, OPF, NCX)

final class XNode {
    let name: String               // local name, lowercased
    var attrs: [String: String]    // keys: local name, lowercased (also the qualified name)
    var children: [XNode] = []
    var text = ""
    weak var parent: XNode?

    init(name: String, attrs: [String: String]) {
        self.name = name
        self.attrs = attrs
    }

    func attr(_ key: String) -> String? { attrs[key] }

    func all(_ name: String) -> [XNode] {
        var out: [XNode] = []
        func walk(_ n: XNode) {
            for c in n.children {
                if c.name == name { out.append(c) }
                walk(c)
            }
        }
        walk(self)
        return out
    }

    func first(_ name: String) -> XNode? { all(name).first }

    var fullText: String {
        var s = text
        for c in children { s += c.fullText }
        return s
    }
}

final class XMLTreeBuilder: NSObject, XMLParserDelegate {
    let root = XNode(name: "#root", attrs: [:])
    private var current: XNode

    override init() {
        current = root
        super.init()
    }

    static func parse(_ data: Data) -> XNode {
        let b = XMLTreeBuilder()
        let p = XMLParser(data: data)
        p.shouldProcessNamespaces = true
        p.shouldResolveExternalEntities = false
        p.delegate = b
        p.parse()   // on error we keep whatever was parsed so far
        return b.root
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        var a: [String: String] = [:]
        for (k, v) in attributeDict {
            let lk = k.lowercased()
            a[lk] = v
            if let colon = lk.lastIndex(of: ":") { a[String(lk[lk.index(after: colon)...])] = v }
        }
        let local = elementName.split(separator: ":").last.map(String.init) ?? elementName
        let node = XNode(name: local.lowercased(), attrs: a)
        node.parent = current
        current.children.append(node)
        current = node
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        current = current.parent ?? root
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        current.text += string
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        current.text += String(decoding: CDATABlock, as: UTF8.self)
    }
}

// MARK: - Paths inside the container

enum EpubPath {
    static func directory(of path: String) -> String {
        guard let i = path.lastIndex(of: "/") else { return "" }
        return String(path[...i])
    }

    /// Splits "a/b.xhtml#frag" into ("a/b.xhtml", "frag").
    static func split(_ href: String) -> (path: String, fragment: String?) {
        var h = href
        if let q = h.firstIndex(of: "?") , !h[..<q].contains("#") { h = String(h[..<q]) }
        guard let i = h.firstIndex(of: "#") else { return (h, nil) }
        let frag = String(h[h.index(after: i)...])
        return (String(h[..<i]), frag.isEmpty ? nil : (frag.removingPercentEncoding ?? frag))
    }

    static func hasScheme(_ href: String) -> Bool {
        guard let colon = href.firstIndex(of: ":") else { return false }
        let scheme = href[..<colon]
        return !scheme.isEmpty && scheme.allSatisfy { $0.isLetter || $0.isNumber || "+-.".contains($0) }
    }

    /// Resolves an href (without fragment) relative to the file `base`.
    static func resolve(_ href: String, relativeTo base: String) -> String {
        let decoded = href.removingPercentEncoding ?? href
        let joined = decoded.hasPrefix("/") ? String(decoded.dropFirst()) : directory(of: base) + decoded
        var parts: [Substring] = []
        for comp in joined.split(separator: "/", omittingEmptySubsequences: true) {
            if comp == "." { continue }
            if comp == ".." { if !parts.isEmpty { parts.removeLast() }; continue }
            parts.append(comp)
        }
        return parts.joined(separator: "/")
    }
}

// MARK: - Book model

struct ManifestItem {
    let id: String
    let path: String          // full path inside the container
    let mediaType: String
    let properties: [String]

    var isImage: Bool { mediaType.hasPrefix("image/") }
    var isHTML: Bool { mediaType.contains("html") }
}

struct TocEntry {
    let title: String
    let path: String
    let fragment: String?
    let depth: Int
}

final class EpubBook {
    let container: EpubContainer
    private(set) var opfPath = ""
    private(set) var version = ""
    private(set) var title = ""
    private(set) var creators: [String] = []
    private(set) var language = ""
    private(set) var publisher = ""
    private(set) var date = ""
    private(set) var bookDescription = ""
    private(set) var subjects: [String] = []
    private(set) var isbn = ""
    private(set) var series = ""
    private(set) var manifest: [String: ManifestItem] = [:]
    private(set) var manifestByPath: [String: ManifestItem] = [:]
    private(set) var spine: [ManifestItem] = []
    private(set) var coverPath: String?
    private(set) var toc: [TocEntry] = []

    /// - Parameter coverOnly: skip the table of contents (enough for thumbnails).
    init(url: URL, coverOnly: Bool = false) throws {
        container = try openContainer(at: url)
        try parsePackage()
        if title.isEmpty { title = url.deletingPathExtension().lastPathComponent }
        findCover()
        if !coverOnly { parseToc() }
    }

    private func parsePackage() throws {
        if let c = container.data(for: "META-INF/container.xml") {
            let tree = XMLTreeBuilder.parse(c)
            opfPath = tree.all("rootfile").first(where: {
                ($0.attr("media-type") ?? "").contains("oebps-package")
            })?.attr("full-path") ?? tree.first("rootfile")?.attr("full-path") ?? ""
        }
        guard !opfPath.isEmpty, let opfData = container.data(for: opfPath) else { throw EpubError.noPackage }
        let opf = XMLTreeBuilder.parse(opfData)
        version = opf.first("package")?.attr("version") ?? ""

        let meta = opf.first("metadata") ?? opf
        func texts(_ name: String) -> [String] {
            meta.all(name).map { $0.fullText.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        }
        title = texts("title").first ?? ""
        creators = texts("creator")
        language = texts("language").first ?? ""
        publisher = texts("publisher").first ?? ""
        date = texts("date").first.map { String($0.prefix(10)) } ?? ""
        bookDescription = texts("description").first ?? ""
        subjects = texts("subject")
        for id in meta.all("identifier") {
            let v = id.fullText.trimmingCharacters(in: .whitespacesAndNewlines)
            let scheme = (id.attr("scheme") ?? "").lowercased()
            let digits = v.lowercased().replacingOccurrences(of: "urn:isbn:", with: "")
            if scheme == "isbn" || v.lowercased().hasPrefix("urn:isbn:") ||
                (digits.filter(\.isNumber).count >= 10 && (digits.hasPrefix("978") || digits.hasPrefix("979"))) {
                isbn = digits
                break
            }
        }
        for m in meta.all("meta") {
            if m.attr("name") == "calibre:series", let s = m.attr("content") { series = s }
            if m.attr("property") == "belongs-to-collection" { series = m.fullText.trimmingCharacters(in: .whitespacesAndNewlines) }
        }

        for item in opf.all("item") {
            guard let id = item.attr("id"), let href = item.attr("href") else { continue }
            let path = EpubPath.resolve(EpubPath.split(href).path, relativeTo: opfPath)
            let mi = ManifestItem(id: id, path: path,
                                  mediaType: (item.attr("media-type") ?? "").lowercased(),
                                  properties: (item.attr("properties") ?? "").split(separator: " ").map(String.init))
            manifest[id] = mi
            manifestByPath[path] = mi
        }
        let spineNode = opf.first("spine")
        for ref in spineNode?.all("itemref") ?? [] {
            if let idref = ref.attr("idref"), let item = manifest[idref] { spine.append(item) }
        }
        // NCX id for EPUB 2 table of contents
        if let tocId = spineNode?.attr("toc") { ncxId = tocId }

        // cover hints from metadata
        for m in meta.all("meta") where m.attr("name") == "cover" {
            if let content = m.attr("content") { coverHint = content }
        }
        // EPUB 2 guide
        for ref in opf.all("reference") where (ref.attr("type") ?? "").lowercased() == "cover" {
            if let href = ref.attr("href") {
                guidePath = EpubPath.resolve(EpubPath.split(href).path, relativeTo: opfPath)
            }
        }
    }

    private var ncxId: String?
    private var coverHint: String?
    private var guidePath: String?

    private func findCover() {
        if let item = manifest.values.first(where: { $0.properties.contains("cover-image") }) {
            coverPath = item.path; return
        }
        if let hint = coverHint {
            if let item = manifest[hint], item.isImage { coverPath = item.path; return }
            let asPath = EpubPath.resolve(hint, relativeTo: opfPath)
            if let item = manifestByPath[asPath], item.isImage { coverPath = item.path; return }
            if let item = manifest.values.first(where: { $0.isImage && $0.path.hasSuffix("/" + hint) }) {
                coverPath = item.path; return
            }
        }
        let images = manifest.values.filter(\.isImage).sorted { $0.path < $1.path }
        if let item = images.first(where: { $0.id.lowercased().contains("cover") || ($0.path as NSString).lastPathComponent.lowercased().contains("cover") }) {
            coverPath = item.path; return
        }
        // first image referenced by the cover page (guide) or the first spine document
        let pages = [guidePath, spine.first?.path].compactMap { $0 }
        for page in pages {
            if let img = firstImage(inDocument: page) { coverPath = img; return }
        }
    }

    private func firstImage(inDocument path: String) -> String? {
        guard let data = container.data(for: path) else { return nil }
        let html = HTMLText.decode(data)
        let re = try! NSRegularExpression(pattern: #"(?:src|xlink:href|href)\s*=\s*["']([^"']+\.(?:jpe?g|png|gif|webp))["']"#, options: [.caseInsensitive])
        guard let m = re.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
              let r = Range(m.range(at: 1), in: html) else { return nil }
        let p = EpubPath.resolve(String(html[r]), relativeTo: path)
        return container.contains(p) ? p : nil
    }

    // MARK: Table of contents

    private func parseToc() {
        if let nav = manifest.values.first(where: { $0.properties.contains("nav") }),
           let data = container.data(for: nav.path) {
            toc = parseNav(HTMLText.decode(data), base: nav.path)
        }
        if toc.isEmpty {
            let ncx = ncxId.flatMap { manifest[$0] } ?? manifest.values.first { $0.mediaType == "application/x-dtbncx+xml" }
            if let ncx, let data = container.data(for: ncx.path) {
                toc = parseNcx(data, base: ncx.path)
            }
        }
    }

    private func parseNcx(_ data: Data, base: String) -> [TocEntry] {
        let tree = XMLTreeBuilder.parse(data)
        guard let navMap = tree.first("navmap") else { return [] }
        var out: [TocEntry] = []
        func walk(_ node: XNode, depth: Int) {
            for c in node.children where c.name == "navpoint" {
                let label = c.children.first { $0.name == "navlabel" }?.fullText
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if let src = c.children.first(where: { $0.name == "content" })?.attr("src") {
                    let (p, f) = EpubPath.split(src)
                    out.append(TocEntry(title: label, path: EpubPath.resolve(p, relativeTo: base), fragment: f, depth: depth))
                }
                walk(c, depth: depth + 1)
            }
        }
        walk(navMap, depth: 0)
        return out
    }

    private func parseNav(_ html: String, base: String) -> [TocEntry] {
        // Find the <nav> marked as toc (or the first nav).
        let navRe = try! NSRegularExpression(pattern: #"<nav\b[^>]*>([\s\S]*?)</nav>"#, options: [.caseInsensitive])
        let ns = html as NSString
        let navs = navRe.matches(in: html, range: NSRange(location: 0, length: ns.length))
        guard !navs.isEmpty else { return [] }
        let chosen = navs.first { ns.substring(with: $0.range).prefix(200).lowercased().contains("toc") } ?? navs[0]
        let body = ns.substring(with: chosen.range(at: 1))
        // Walk tags to track <ol> depth and collect <a href>…</a>.
        let tokRe = try! NSRegularExpression(pattern: #"<(/?)(ol|a)\b([^>]*)>|</a>"#, options: [.caseInsensitive])
        let b = body as NSString
        var depth = -1
        var out: [TocEntry] = []
        var openHref: String?
        var openStart = 0
        for m in tokRe.matches(in: body, range: NSRange(location: 0, length: b.length)) {
            let closing = m.range(at: 1).location != NSNotFound && m.range(at: 1).length > 0
            let tag = m.range(at: 2).location != NSNotFound ? b.substring(with: m.range(at: 2)).lowercased() : "a"
            if tag == "ol" {
                depth += closing ? -1 : 1
            } else if !closing && m.range(at: 2).location != NSNotFound {
                let attrs = b.substring(with: m.range(at: 3))
                openHref = HTMLText.attribute("href", in: attrs)
                openStart = m.range.location + m.range.length
            } else if let href = openHref {
                let label = HTMLText.plain(b.substring(with: NSRange(location: openStart, length: m.range.location - openStart)))
                let (p, f) = EpubPath.split(href)
                out.append(TocEntry(title: label, path: p.isEmpty ? base : EpubPath.resolve(p, relativeTo: base),
                                    fragment: f, depth: max(0, depth)))
                openHref = nil
            }
        }
        return out
    }
}

// MARK: - Text helpers

enum HTMLText {
    static func decode(_ data: Data) -> String {
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            return String(data: data, encoding: .utf16) ?? ""
        }
        if let s = String(data: data, encoding: .utf8) { return s }
        let head = String(decoding: data.prefix(200), as: UTF8.self).lowercased()
        if head.contains("1250") { return String(data: data, encoding: .windowsCP1250) ?? "" }
        if head.contains("1252") { return String(data: data, encoding: .windowsCP1252) ?? "" }
        if head.contains("8859-2") { return String(data: data, encoding: .isoLatin2) ?? "" }
        return String(data: data, encoding: .isoLatin1) ?? String(decoding: data, as: UTF8.self)
    }

    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    static func unescape(_ s: String) -> String {
        guard s.contains("&") else { return s }
        var r = s
        for (k, v) in ["&lt;": "<", "&gt;": ">", "&quot;": "\"", "&apos;": "'", "&#39;": "'", "&nbsp;": " "] {
            r = r.replacingOccurrences(of: k, with: v)
        }
        let num = try! NSRegularExpression(pattern: "&#(x?)([0-9a-fA-F]+);")
        let ns = r as NSString
        var out = ""
        var last = 0
        for m in num.matches(in: r, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            let hex = ns.substring(with: m.range(at: 1)) == "x"
            if let v = UInt32(ns.substring(with: m.range(at: 2)), radix: hex ? 16 : 10), let u = Unicode.Scalar(v) {
                out.unicodeScalars.append(u)
            }
            last = m.range.location + m.range.length
        }
        out += ns.substring(from: last)
        return out.replacingOccurrences(of: "&amp;", with: "&")
    }

    /// Strips tags and entities, collapses whitespace.
    static func plain(_ html: String) -> String {
        let noTags = html.replacingOccurrences(of: #"<[^>]+>"#, with: " ", options: .regularExpression)
        return unescape(noTags)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func attribute(_ name: String, in attrs: String) -> String? {
        let re = try! NSRegularExpression(pattern: "\\b\(name)\\s*=\\s*(\"([^\"]*)\"|'([^']*)')", options: [.caseInsensitive])
        let ns = attrs as NSString
        guard let m = re.firstMatch(in: attrs, range: NSRange(location: 0, length: ns.length)) else { return nil }
        let r = m.range(at: 2).location != NSNotFound ? m.range(at: 2) : m.range(at: 3)
        return unescape(ns.substring(with: r))
    }
}
