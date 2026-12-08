import Foundation
import QuickLookUI
import UniformTypeIdentifiers

/// Space-bar preview: renders the book as one HTML page with images as attachments.
final class PreviewProvider: QLPreviewProvider, QLPreviewingController {
    func providePreview(for request: QLFilePreviewRequest) async throws -> QLPreviewReply {
        let book = try EpubBook(url: request.fileURL)
        let output = PreviewBuilder(book: book, resourcePrefix: "cid:").build()
        let html = Data(output.html.utf8)
        var attachments: [String: QLPreviewReplyAttachment] = [:]
        for r in output.resources {
            let type = UTType(mimeType: r.mimeType) ?? .data
            attachments[r.key] = QLPreviewReplyAttachment(data: r.data, contentType: type)
        }
        let title = book.title
        return QLPreviewReply(dataOfContentType: .html, contentSize: CGSize(width: 860, height: 1100)) { reply in
            reply.stringEncoding = .utf8
            reply.title = title
            reply.attachments = attachments
            return html
        }
    }
}
