import Foundation
import ImageIO
import QuickLookThumbnailing

/// Finder icons: the book's cover image.
final class ThumbnailProvider: QLThumbnailProvider {
    enum Failure: Error { case noCover }

    override func provideThumbnail(for request: QLFileThumbnailRequest,
                                   _ handler: @escaping (QLThumbnailReply?, Error?) -> Void) {
        do {
            let book = try EpubBook(url: request.fileURL, coverOnly: true)
            guard let path = book.coverPath, let data = book.container.data(for: path),
                  let source = CGImageSourceCreateWithData(data as CFData, nil) else {
                handler(nil, Failure.noCover)
                return
            }
            let maxSize = request.maximumSize
            let maxPixels = max(maxSize.width, maxSize.height) * request.scale
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: max(16, maxPixels),
            ]
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
                  image.width > 0, image.height > 0 else {
                handler(nil, Failure.noCover)
                return
            }
            let iw = CGFloat(image.width), ih = CGFloat(image.height)
            let scale = min(maxSize.width / iw, maxSize.height / ih)
            let size = CGSize(width: max(1, (iw * scale).rounded()), height: max(1, (ih * scale).rounded()))
            let reply = QLThumbnailReply(contextSize: size) { context -> Bool in
                context.interpolationQuality = .high
                context.draw(image, in: CGRect(origin: .zero, size: size))
                return true
            }
            handler(reply, nil)
        } catch {
            handler(nil, error)
        }
    }
}
