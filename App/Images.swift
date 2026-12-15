import Foundation
import CryptoKit
import zlib

struct FileStamp: Equatable, Sendable {
    let device: dev_t
    let inode: ino_t
    let length: Int64
    let modified: Int
    let nanos: Int
    let changed: Int
    let changeNanos: Int

    init(_ fd: Int32, directory: Bool = false) throws {
        var s = stat()
        guard fstat(fd, &s) == 0, s.st_mode & S_IFMT == (directory ? S_IFDIR : S_IFREG)
        else { throw Failure("Neplatný súbor alebo priečinok.") }
        device = s.st_dev
        inode = s.st_ino
        length = s.st_size
        modified = s.st_mtimespec.tv_sec
        nanos = s.st_mtimespec.tv_nsec
        changed = s.st_ctimespec.tv_sec
        changeNanos = s.st_ctimespec.tv_nsec
    }

    static func openImage(_ url: URL) throws -> Int32 {
        let fd = open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { throw Failure.posix("IMG") }
        do { _ = try FileStamp(fd); return fd }
        catch { close(fd); throw error }
    }
}

struct ImageInfo: Equatable, Sendable {
    let url: URL
    let stamp: FileStamp
    let bytes: Int64
    let digest: String
    let layout: Layout
    let block: Int
    func check(_ fd: Int32) throws {
        let current = try FileStamp.openImage(url)
        defer { close(current) }
        guard try FileStamp(fd) == stamp, try FileStamp(current) == stamp else {
            throw Failure("Obraz sa od kontroly zmenil. Vyber ho znova.")
        }
    }
}

// Use a duplicate so zlib can close its stream without releasing the pinned descriptor.
final class Gzip {
    private var stream: gzFile?
    init(_ fd: Int32, writing: Bool) throws {
        let copy = dup(fd)
        guard copy >= 0 else { throw Failure.posix("dup") }
        guard let file = gzdopen(copy, writing ? "wb1" : "rb") else {
            close(copy)
            throw Failure("gzip • open")
        }
        stream = file
        gzbuffer(file, 256 * 1024)
        if !writing && gzdirect(file) != 0 { try? finish(); throw Failure("Neplatná hlavička gzip.") }
    }
    deinit { try? finish() }
    func finish() throws {
        guard let file = stream else { return }
        stream = nil
        guard gzclose(file) == Z_OK else { throw Failure("gzip • neúplný súbor") }
    }
    func read(_ buffer: UnsafeMutableRawPointer, _ count: Int) throws -> Int {
        let count = gzread(stream, buffer, UInt32(count))
        var code: Int32 = 0
        let message = gzerror(stream, &code)
        guard count >= 0, code == Z_OK || code == Z_STREAM_END else {
            throw Failure("gzip • " + String(cString: message!))
        }
        return Int(count)
    }
    func write(_ buffer: UnsafeRawPointer, _ count: Int) throws {
        guard gzwrite(stream, buffer, UInt32(count)) == count else { throw Failure("gzip • zápis zlyhal") }
    }
}

enum Images {
    static let chunk = 4 * 1024 * 1024
    typealias Progress = (Int64) -> Void

    static func write(_ fd: Int32, _ buffer: UnsafeRawPointer, _ count: Int, block: Int = 1) throws {
        var offset = 0
        while offset < count {
            try Task.checkCancellation()
            let n = Darwin.write(fd, buffer + offset, count - offset)
            if n < 0 && errno == EINTR { continue }
            guard n > 0 else { throw Failure.posix("Zápis") }
            guard n % block == 0 else { throw Failure("Neúplný sektor pri zápise.") }
            offset += n
        }
    }

    // One bounded stream for preflight, verification, and the actual restore.
    static func stream(_ fd: Int32, gzip: Bool, limit: Int64, progress: Progress,
                       consume: (UnsafeRawBufferPointer, Int64) throws -> Void) throws -> (Int64, String) {
        guard lseek(fd, 0, SEEK_SET) == 0 else { throw Failure.posix("IMG • seek") }
        let reader = try gzip ? Gzip(fd, writing: false) : nil
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: chunk, alignment: 4096)
        defer { buffer.deallocate() }
        var done: Int64 = 0, digest = SHA256()
        while true {
            try Task.checkCancellation()
            var count = 0
            while count < chunk {
                let n: Int
                if let reader { n = try reader.read(buffer + count, chunk - count) }
                else {
                    n = Darwin.read(fd, buffer + count, chunk - count)
                    if n < 0 && errno == EINTR { continue }
                    guard n >= 0 else { throw Failure.posix("IMG • čítanie") }
                }
                if n == 0 { break }
                count += n
                guard Int64(count) <= limit - done else { throw Failure("Obraz je väčší ako cieľová karta.") }
            }
            if count == 0 { break }
            let bytes = UnsafeRawBufferPointer(start: buffer, count: count)
            digest.update(bufferPointer: bytes)
            try consume(bytes, done)
            done += Int64(count)
            progress(done)
        }
        try reader?.finish()
        return (done, hex(digest.finalize()))
    }

    static func hex(_ digest: SHA256.Digest) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }

    static func inspect(_ url: URL, capacity: Int64, block: Int, progress: Progress) throws -> ImageInfo {
        let name = url.lastPathComponent.lowercased()
        let gzip = name.hasSuffix(".img.gz")
        guard name.hasSuffix(".img") || gzip else { throw Failure("Vyber súbor .img alebo .img.gz.") }
        let fd = try FileStamp.openImage(url)
        defer { close(fd) }
        let stamp = try FileStamp(fd)
        if !gzip && stamp.length > capacity { throw Failure("Obraz je väčší ako cieľová karta.") }
        var prefix = Data()
        let (size, hash) = try stream(fd, gzip:gzip, limit:capacity, progress:progress) { data, offset in
            if offset == 0 { prefix = Data(data) }
        }
        let sector = block == 0 ? (prefix.count >= 8192 && prefix[4096..<4104].elementsEqual("EFI PART".utf8) ? 4096 : 512) : block
        guard [512,1024,2048,4096].contains(sector), size % Int64(sector) == 0 else { throw Failure("Neúplný sektor obrazu.") }
        let map = try prefix.withUnsafeBytes { try ImageMap.parse($0, block:sector, limit:size) }
        let result = ImageInfo(url:url, stamp:stamp, bytes:size, digest:hash, layout:map, block:sector)
        try result.check(fd)
        return result
    }

    static func restore(_ image: ImageInfo, to output: Int32, capacity: Int64, block: Int,
                        progress: Progress, validate: () throws -> Void) throws {
        guard image.block == block, image.bytes > 0, image.bytes <= capacity, image.bytes % Int64(block) == 0 else {
            throw Failure("Obraz nezodpovedá veľkosti karty.")
        }
        let fd = try FileStamp.openImage(image.url)
        defer { close(fd) }
        try image.check(fd)
        progress(0)
        let (size, hash) = try stream(fd, gzip: image.url.pathExtension.lowercased() == "gz",
                                      limit: image.bytes, progress: progress) { data, offset in
            guard data.count % block == 0 else { throw Failure("Neúplný sektor obrazu.") }
            if offset == 0 { try image.check(fd); try validate() }
            guard try FileStamp(fd) == image.stamp else { throw Failure("Obraz sa počas obnovy zmenil.") }
            try write(output, data.baseAddress!, data.count, block: block)
        }
        guard size == image.bytes, hash == image.digest else { throw Failure("SHA-256 • obraz sa zmenil.") }
        guard fsync(output) == 0 else { throw Failure.posix("Synchronizácia karty") }
        try image.check(fd)
        try validate()
    }
}
