import Foundation

struct IncompleteBackup: LocalizedError {
    let file: PartialFile
    var errorDescription: String? { Messages.localized("Našla sa nedokončená záloha.") }
}

struct PartialFile: Identifiable {
    let url: URL
    let stamp: FileStamp
    var id: URL { url }

    static func find(in dir: URL) throws -> [PartialFile] {
        try FileManager.default.contentsOfDirectory(at:dir, includingPropertiesForKeys:nil).compactMap { url in
            let name = url.lastPathComponent
            guard name.hasPrefix(".pimac-"), name.hasSuffix(".partial"),
                  UUID(uuidString:String(name.dropFirst(7).dropLast(8))) != nil,
                  let fd = try? FileStamp.openImage(url) else { return nil }
            defer { close(fd) }
            guard flock(fd, LOCK_EX | LOCK_NB) == 0, let stamp = try? FileStamp(fd) else { return nil }
            return PartialFile(url:url, stamp:stamp)
        }
    }

    func trash() throws {
        let fd = try FileStamp.openImage(url)
        defer { close(fd) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0, try FileStamp(fd) == stamp else {
            throw Failure("Dočasný súbor sa zmenil.")
        }
        try FileManager.default.trashItem(at:url, resultingItemURL:nil)
    }
}

enum BackupFiles {
    static func probe(_ dir: Int32) throws {
        let name = ".pimac-write-\(UUID().uuidString)"
        let fd = openat(dir,name,O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW,0o600)
        guard fd >= 0 else { throw Failure.posix("Priečinok zálohy") }
        defer { close(fd) }
        guard unlinkat(dir,name,0) == 0 else { throw Failure.posix("Priečinok zálohy") }
        var byte: UInt8 = 0
        guard Darwin.write(fd,&byte,1) == 1, fsync(fd) == 0 else { throw Failure.posix("Priečinok zálohy") }
    }

    static func rejectPartial(_ dir: Int32, target: URL) throws {
        let partial = target.appendingPathExtension("partial")
        guard let stamp = try existing(dir,partial.lastPathComponent) else { return }
        throw IncompleteBackup(file:PartialFile(url:partial,stamp:stamp))
    }

    static func named(_ url: URL, gzip: Bool) -> URL {
        let lower = url.lastPathComponent.lowercased()
        if lower.hasSuffix(gzip ? ".img.gz" : ".img") { return url }
        if lower.hasSuffix(".img.gz") { return url.deletingPathExtension() }
        if lower.hasSuffix(".img") { return url.appendingPathExtension("gz") }
        return url.appendingPathExtension(gzip ? "img.gz" : "img")
    }

    static func existing(_ dir: Int32, _ name: String) throws -> FileStamp? {
        var s = stat()
        if fstatat(dir,name,&s,AT_SYMLINK_NOFOLLOW) != 0 {
            if errno == ENOENT { return nil }
            throw Failure.posix("IMG")
        }
        guard s.st_mode & S_IFMT == S_IFREG, s.st_nlink == 1 else { throw Failure("Neplatný súbor alebo priečinok.") }
        let fd = openat(dir,name,O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { throw Failure.posix("IMG") }
        defer { close(fd) }
        return try FileStamp(fd)
    }

    static func snapshot(_ target: URL) throws -> FileStamp? {
        let dir = open(target.deletingLastPathComponent().path,O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard dir >= 0 else { throw Failure.posix("Priečinok zálohy") }
        defer { close(dir) }
        return try existing(dir,target.lastPathComponent)
    }

    // Swap only the file approved by the user. On unsupported volumes keep the original.
    static func publish(_ dir: Int32, temp: String, name: String, replace: FileStamp?) throws {
        guard try existing(dir,name) == replace else { throw Failure("Cieľový súbor sa zmenil.") }
        let flags = UInt32(replace == nil ? RENAME_EXCL : RENAME_SWAP)
        guard renameatx_np(dir,temp,dir,name,flags) == 0 else { throw Failure.posix("Dokončenie IMG") }
        guard let old = replace else { return }
        guard let moved = try existing(dir,temp), moved.device == old.device, moved.inode == old.inode,
              moved.length == old.length, moved.modified == old.modified, moved.nanos == old.nanos else {
            _ = renameatx_np(dir,temp,dir,name,UInt32(RENAME_SWAP))
            throw Failure("Cieľový súbor sa zmenil.")
        }
        guard unlinkat(dir,temp,0) == 0 else { throw Failure.posix("IMG • cleanup") }
    }
}

struct OperationLog {
    static var directory: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/PiMacImager",isDirectory:true)
    }
    let file: URL
    init(_ action: Operation, directory: URL = Self.directory) throws {
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let stamp = ISO8601DateFormatter().string(from:Date()).replacingOccurrences(of:":",with:"-")
        file = directory.appendingPathComponent("\(stamp)-\(action.rawValue)-\(UUID().uuidString.prefix(8)).log")
        let fd = open(file.path,O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC,0o600)
        guard fd >= 0 else { throw Failure.posix("Log") }
        close(fd)
    }
    func append(_ text: String) throws {
        let fd = open(file.path,O_WRONLY | O_APPEND | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw Failure.posix("Log") }
        defer { close(fd) }
        try Data((text+"\n").utf8).withUnsafeBytes { try Images.write(fd,$0.baseAddress!,$0.count) }
    }
}
