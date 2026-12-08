# EpubLook

Free Quick Look support for **EPUB** books on macOS 14+ (works on macOS 15 and later, where the old
`.qlgenerator` plugins no longer load).

- **Space-bar preview** in Finder: cover, title, authors, series, publisher, language, ISBN, description,
  a clickable table of contents and the full text with images. Follows light/dark mode.
- **Finder thumbnails**: the book's cover as the file icon.

Supports zipped `.epub` files (EPUB 2 and 3) and unpacked EPUB folders (the package format Apple Books uses).
No dependencies – a small built-in ZIP reader and XML/HTML processing in Swift.
The app's interface text is in Slovak.

## Build & install

Requires Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```bash
./build.sh
```

This builds the app, copies it to `/Applications/EpubLook.app` and registers the extensions.
Open the app once if the preview does not show up. If needed, enable it in
**System Settings → General → Login Items & Extensions → Quick Look**.

### Signing

`project.yml` signs with a *Developer ID Application* certificate of team `3DCV4R4BUG`.
To build it yourself, change `DEVELOPMENT_TEAM` (and `CODE_SIGN_IDENTITY` if you use an
*Apple Development* certificate) to your own. Quick Look extensions must be signed and sandboxed.

## Layout

| Path | What |
|------|------|
| `Shared/Container.swift` | ZIP reader (stored + deflate via Compression.framework) and folder container |
| `Shared/Epub.swift` | `container.xml` / OPF / NCX / nav parsing, cover detection |
| `Shared/PreviewBuilder.swift` | Builds the single HTML preview page and its image attachments |
| `Preview/` | Quick Look preview extension (data-based `QLPreviewProvider`) |
| `Thumbnail/` | Quick Look thumbnail extension (`QLThumbnailProvider`) |
| `App/` | Minimal host app |
| `Tools/epubdump/` | Command-line test tool that renders the preview HTML to a folder |

Test tool:

```bash
swiftc -O Shared/*.swift Tools/epubdump/main.swift -o /tmp/epubdump
/tmp/epubdump book.epub /tmp/out && open /tmp/out/index.html
```

## License

[MIT](LICENSE)
