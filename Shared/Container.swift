import Foundation
import Compression

/// Source of files inside an EPUB: either a ZIP archive (.epub file) or an unpacked folder (Books' package format).
protocol EpubContainer {
    func data(for path: String) -> Data?
    func contains(_ path: String) -> Bool
}

enum EpubError: Error {
    case notZip
    case corrupt
    case noPackage
}

func openContainer(at url: URL) throws -> EpubContainer {
    var isDir: ObjCBool = false
    if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
        return FolderContainer(root: url)
    }
    return try ZipArchive(url: url)
}

// MARK: - Folder

final class FolderContainer: EpubContainer {
    let root: URL
    init(root: URL) { self.root = root }

    func data(for path: String) -> Data? {
        try? Data(contentsOf: root.appendingPathComponent(path), options: .mappedIfSafe)
    }

    func contains(_ path: String) -> Bool {
        FileManager.default.fileExists(atPath: root.appendingPathComponent(path).path)
    }
}

// MARK: - ZIP

/// Minimal read-only ZIP reader (stored + deflate), enough for EPUB.
final class ZipArchive: EpubContainer {
    struct Entry {
        let name: String
        let method: UInt16
        let compressedSize: Int
        let uncompressedSize: Int
        let localHeaderOffset: Int
    }

    /// Refuse to inflate a single entry larger than this (protects the extension's memory).
    static let maxEntrySize = 256 * 1024 * 1024

    private let data: Data
    private var entries: [String: Entry] = [:]
    private var lowercased: [String: String] = [:]

    init(url: URL) throws {
        data = try Data(contentsOf: url, options: .alwaysMapped)
        try readCentralDirectory()
    }

    func contains(_ path: String) -> Bool { entry(for: path) != nil }

    func data(for path: String) -> Data? {
        guard let e = entry(for: path) else { return nil }
        let lh = e.localHeaderOffset
        guard lh + 30 <= data.count, u32(lh) == 0x0403_4b50 else { return nil }
        let start = lh + 30 + Int(u16(lh + 26)) + Int(u16(lh + 28))
        guard start + e.compressedSize <= data.count else { return nil }
        let raw = data.subdata(in: start ..< start + e.compressedSize)
        switch e.method {
        case 0:
            return raw
        case 8:
            return inflate(raw, expected: e.uncompressedSize)
        default:
            return nil
        }
    }

    private func entry(for path: String) -> Entry? {
        if let e = entries[path] { return e }
        if let real = lowercased[path.lowercased()] { return entries[real] }
        return nil
    }

    private func inflate(_ src: Data, expected: Int) -> Data? {
        if expected == 0 { return Data() }
        guard expected <= Self.maxEntrySize, !src.isEmpty else { return nil }
        var out = Data(count: expected)
        let written = out.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) -> Int in
            src.withUnsafeBytes { (s: UnsafeRawBufferPointer) -> Int in
                compression_decode_buffer(
                    dst.bindMemory(to: UInt8.self).baseAddress!, expected,
                    s.bindMemory(to: UInt8.self).baseAddress!, src.count,
                    nil, COMPRESSION_ZLIB)
            }
        }
        guard written > 0 else { return nil }
        if written < expected { out.removeSubrange(written ..< expected) }
        return out
    }

    private func readCentralDirectory() throws {
        let n = data.count
        guard n >= 22 else { throw EpubError.notZip }
        var eocd = -1
        var i = n - 22
        let lowest = max(0, n - 22 - 0xFFFF)
        while i >= lowest {
            if u32(i) == 0x0605_4b50 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { throw EpubError.notZip }
        let count = Int(u16(eocd + 10))
        var p = Int(u32(eocd + 16))
        guard p < n else { throw EpubError.corrupt }
        for _ in 0 ..< count {
            guard p + 46 <= n, u32(p) == 0x0201_4b50 else { break }
            let flags = u16(p + 8)
            let method = u16(p + 10)
            let comp = Int(u32(p + 20))
            let uncomp = Int(u32(p + 24))
            let nameLen = Int(u16(p + 28))
            let extraLen = Int(u16(p + 30))
            let commentLen = Int(u16(p + 32))
            let offset = Int(u32(p + 42))
            guard p + 46 + nameLen <= n else { break }
            let nameData = data.subdata(in: p + 46 ..< p + 46 + nameLen)
            let name = (flags & 0x0800 != 0 ? String(data: nameData, encoding: .utf8) : nil)
                ?? String(data: nameData, encoding: .utf8)
                ?? String(decoding: nameData, as: UTF8.self)
            if !name.hasSuffix("/") {
                entries[name] = Entry(name: name, method: method, compressedSize: comp,
                                      uncompressedSize: uncomp, localHeaderOffset: offset)
                lowercased[name.lowercased()] = name
            }
            p += 46 + nameLen + extraLen + commentLen
        }
        guard !entries.isEmpty else { throw EpubError.corrupt }
    }

    private func u16(_ o: Int) -> UInt16 {
        data.withUnsafeBytes { UInt16(littleEndian: $0.loadUnaligned(fromByteOffset: o, as: UInt16.self)) }
    }

    private func u32(_ o: Int) -> UInt32 {
        data.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: o, as: UInt32.self)) }
    }
}
