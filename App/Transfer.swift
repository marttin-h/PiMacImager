import Foundation
import DiskArbitration

import CryptoKit

enum Operation: String, CaseIterable {
    case read, access, backup, restore, format
    var destructive: Bool { self == .restore || self == .format }
    var writing: Bool { destructive || self == .access }
}

struct Plan: Sendable {
    let action: Operation
    let card: Card
    let file: URL?
    let image: ImageInfo?
    let verify: Bool
    let confirmed: Bool
    let folder: FileStamp?
    let replace: FileStamp?

    func preflight() throws {
        guard !action.writing || card.writable, (!action.destructive && replace == nil) || confirmed else {
            throw Failure("Chýba potvrdenie alebo je karta chránená proti zápisu.")
        }
        if action == .restore {
            guard let image, image.url == file, image.bytes <= card.bytes else { throw Failure("Skontroluj obraz.") }
            let fd = try FileStamp.openImage(image.url)
            defer { close(fd) }
            try image.check(fd)
        }
        if action == .backup {
            guard let file, let folder else { throw Failure("Chýba cieľ zálohy.") }
            let dir = try Transfer.destination(file, bytes: card.bytes, replace:replace)
            defer { close(dir) }
            try Transfer.checkDirectory(dir, folder)
            try BackupFiles.probe(dir)
        }
        try DiskTool.protect(card, file: action == .backup ? file?.deletingLastPathComponent() : file)
        try Task.checkCancellation()
    }
}

enum Transfer {
    typealias Log = (String) -> Void

    // authopen -o O_RDWR has no O_TRUNC. Never use -w or request write access for a backup.
    static func authorized(_ path: String, mode: Int32) throws -> Int32 {
        var sockets: [Int32] = [-1,-1]
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &sockets) == 0 else { throw Failure.posix("socketpair") }
        defer { close(sockets[0]) }
        _ = fcntl(sockets[0], F_SETFD, FD_CLOEXEC)
        let endpoint = FileHandle(fileDescriptor: sockets[1], closeOnDealloc: true)
        let process = Process()
        let errors = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/libexec/authopen")
        process.arguments = ["-stdoutpipe", "-o", String(mode), path]
        process.standardOutput = endpoint
        process.standardError = errors
        process.standardInput = FileHandle.nullDevice
        try process.run()
        try? endpoint.close()
        let detail = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        process.waitUntilExit()
        let fd = receiveDevice(sockets[0])
        guard process.terminationStatus == 0, fd >= 0 else {
            if fd >= 0 { close(fd) }
            throw Failure("authopen (\(process.terminationStatus)) – " + (detail.isEmpty ? "Prístup nebol udelený." : detail))
        }
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        return fd
    }

    static func run(_ plan: Plan, log: Log, progress: (Int64, Bool) -> Void) throws -> Bool {
        let card = plan.card, action = plan.action, target = plan.file
        guard (!action.destructive && plan.replace == nil) || plan.confirmed else { throw Failure("Chýba potvrdenie.") }
        guard let session = DASessionCreate(nil) else { throw Failure("Disk Arbitration nie je dostupný.") }
        _ = try card.resolve(session)
        try Task.checkCancellation()
        if action == .format { return try DiskTool.format(card, session: session) }
        let mode = action.writing ? O_RDWR : O_RDONLY
        guard mode != O_RDWR || card.writable else { throw Failure("Médium je chránené proti zápisu.") }
        let label = mode == O_RDWR ? "O_RDWR" : "O_RDONLY"
        log("Opening device directly: \(card.path) (\(label))")
        var fd = open(card.path, mode | O_NOFOLLOW | O_CLOEXEC)
        if fd < 0 {
            let code = errno
            let error = Failure.posix("open", code)
            guard code == EACCES || code == EPERM else { throw error }
            log(Messages.localized(error.message, english: true))
            try Task.checkCancellation()
            log("Requesting authorization via authopen (\(label)).")
            fd = try authorized(card.path, mode: mode)
            log("authopen returned an open device descriptor.")
        } else { log("Direct open succeeded without authopen.") }
        defer { close(fd) }
        try Task.checkCancellation()
        _ = try card.resolve(session)
        var handle = stat(), node = stat()
        guard fstat(fd, &handle) == 0, lstat(card.path, &node) == 0,
              handle.st_mode & S_IFMT == S_IFCHR, handle.st_rdev == node.st_rdev,
              fcntl(fd, F_GETFL) & O_ACCMODE == mode else { throw Failure("Nesúhlasí zariadenie alebo režim.") }
        let err = checkGeometry(fd, UInt64(card.bytes), UInt32(card.block))
        guard err == 0 else { throw Failure.posix("Kontrola veľkosti a sektorov", err) }
        log("Device identity and geometry verified, sector size \(card.block) B.")
        switch action {
        case .access:
            log("O_RDWR granted. No data was written.")
        case .read:
            var sample = [UInt8](repeating: 0, count: 4096)
            let n = sample.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
            guard n >= 0 else { throw Failure.posix("Čítanie") }
            guard n == 4096 else { throw Failure("Neúplné čítanie (\(n) B).") }
            log("Read 4096 B.")
        case .backup:
            guard let target else { throw Failure("Chýba cieľ zálohy.") }
            guard let folder = plan.folder else { throw Failure("Chýba priečinok.") }
            try copyImage(from: fd, bytes: card.bytes, block: card.block, target: target,
                          folder: folder, replace:plan.replace, verify: plan.verify, log: log,
                          verifying: { progress($0, true) }, progress: { progress($0, false) }) {
                _ = try card.resolve(session)
            }
            log("IMG • \(card.bytes) B")
        case .restore:
            guard let image = plan.image, image.url == target else { throw Failure("IMG") }
            try DiskTool.protect(card, file: image.url)
            try Images.restore(image, to: fd, capacity: card.bytes, block: card.block,
                               progress: { progress($0, false) }) {
                _ = try card.resolve(session)
            }
        case .format: throw Failure("FAT32")
        }
        return true
    }

    static func checkDirectory(_ dir: Int32, _ expected: FileStamp) throws {
        let now = try FileStamp(dir, directory: true)
        guard now.device == expected.device, now.inode == expected.inode else { throw Failure("Cieľový priečinok sa zmenil.") }
    }

    static func destination(_ target: URL, bytes: Int64, replace: FileStamp? = nil) throws -> Int32 {
        let dir = open(target.deletingLastPathComponent().path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard dir >= 0 else { throw Failure.posix("Priečinok zálohy") }
        var volume = statfs()
        guard fstatfs(dir, &volume) == 0, volume.f_flags & UInt32(MNT_LOCAL) != 0 else {
            close(dir)
            throw Failure("Vyber lokálny priečinok.")
        }
        guard Int64(volume.f_bavail) * Int64(volume.f_bsize) > bytes + 64 * 1024 * 1024 else {
            close(dir)
            throw Failure("Nedostatok miesta na celú kartu a 64 MiB rezervu.")
        }
        let name = target.lastPathComponent.lowercased()
        do {
            guard name.hasSuffix(".img") || name.hasSuffix(".img.gz") else { throw Failure("Vyber súbor .img alebo .img.gz.") }
            try BackupFiles.rejectPartial(dir,target:target)
            guard try BackupFiles.existing(dir,target.lastPathComponent) == replace else { throw Failure("Cieľový súbor sa zmenil.") }
        } catch { close(dir); throw error }
        return dir
    }

    static func copyImage(from fd: Int32, bytes: Int64, block: Int, target: URL,
                          folder: FileStamp? = nil, replace: FileStamp? = nil, verify: Bool = false, log: Log = { _ in },
                          verifying: (Int64) -> Void = { _ in }, progress: (Int64) -> Void, validate: () throws -> Void) throws {
        let dir = try destination(target, bytes: bytes, replace: replace)
        defer { close(dir) }
        if let folder { try checkDirectory(dir, folder) }
        let temp = target.lastPathComponent + ".partial"
        let output = openat(dir, temp, O_RDWR | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard output >= 0 else { throw Failure.posix("Vytvorenie IMG") }
        var committed = false
        defer {
            // A swap may leave another file under the old temporary name. Never remove it.
            var ours = stat(), current = stat()
            if !committed, fstat(output,&ours) == 0, fstatat(dir,temp,&current,AT_SYMLINK_NOFOLLOW) == 0,
               current.st_dev == ours.st_dev, current.st_ino == ours.st_ino { unlinkat(dir,temp,0) }
            close(output)
        }
        guard flock(output,LOCK_EX | LOCK_NB) == 0 else { throw Failure.posix("IMG • lock") }
        let gzip = target.pathExtension.lowercased() == "gz"
        let writer = try gzip ? Gzip(output, writing: true) : nil
        var hash = SHA256()
        let capacity = Images.chunk
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: capacity, alignment: 4096)
        defer { buffer.deallocate() }
        var done: Int64 = 0
        progress(0)
        while done < bytes {
            try Task.checkCancellation()
            let n = Darwin.read(fd, buffer, min(capacity, Int(bytes - done)))
            if n < 0 && errno == EINTR { continue }
            guard n >= 0 else { throw Failure.posix("Čítanie karty") }
            guard n > 0, n % block == 0 else { throw Failure("Neúplné dáta na pozícii \(done).") }
            if verify { hash.update(bufferPointer: UnsafeRawBufferPointer(start: buffer, count: n)) }
            if let writer { try writer.write(buffer, n) }
            else { try Images.write(output, buffer, n) }
            done += Int64(n)
            progress(done)
        }
        try writer?.finish()
        guard fsync(output) == 0 else { throw Failure.posix("Synchronizácia IMG") }
        let saved = try FileStamp(output)
        if verify {
            verifying(0)
            let (size, digest) = try Images.stream(output, gzip: gzip, limit: bytes, progress: verifying) { _,_ in }
            guard size == bytes, digest == Images.hex(hash.finalize()) else { throw Failure("SHA-256 • nezhoda dát") }
            log("SHA-256 ✓ \(digest)")
        }
        guard try FileStamp(output) == saved else { throw Failure("Záloha sa počas overenia zmenila.") }
        try validate()
        try Task.checkCancellation()
        let check = openat(dir, temp, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard check >= 0 else { throw Failure.posix("IMG") }
        defer { close(check) }
        guard try FileStamp(check) == saved else { throw Failure("Dočasný súbor sa zmenil.") }
        try BackupFiles.publish(dir,temp:temp,name:target.lastPathComponent,replace:replace)
        committed = true
    }
}
