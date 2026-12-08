import Foundation

// Test tool: epubdump <book.epub> <outdir>  → writes outdir/index.html + resources, prints a summary.
let args = CommandLine.arguments
guard args.count >= 3 else {
    print("usage: epubdump <book.epub> <outdir>")
    exit(2)
}
let url = URL(fileURLWithPath: args[1])
let out = URL(fileURLWithPath: args[2])
let t0 = Date()
do {
    let book = try EpubBook(url: url)
    let result = PreviewBuilder(book: book, resourcePrefix: "").build()
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    try result.html.write(to: out.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
    for r in result.resources { try r.data.write(to: out.appendingPathComponent(r.key)) }
    let ms = Int(Date().timeIntervalSince(t0) * 1000)
    print("""
    title=\(book.title) | authors=\(book.creators) | cover=\(book.coverPath ?? "-")
    spine=\(book.spine.count) toc=\(book.toc.count) shown=\(result.chaptersShown)/\(result.chaptersTotal) \
    html=\(result.html.utf8.count / 1024)KB resources=\(result.resources.count) time=\(ms)ms
    """)
} catch {
    print("ERROR: \(error)")
    exit(1)
}
