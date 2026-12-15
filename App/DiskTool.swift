import Foundation
import DiskArbitration
import IOKit

struct Partition: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let kind: String
    let bytes: Int64
    var offset: Int64 = 0
    var type: String {
        switch kind {
        case "DOS_FAT_32", "Windows_FAT_32": return "FAT32"
        case "Windows_FAT_16", "DOS_FAT_16": return "FAT16"
        case "Windows_FAT_12": return "FAT12"
        case "Apple_APFS": return "APFS"
        case "Apple_HFS": return "HFS+"
        default: return kind.isEmpty ? "—" : kind.replacingOccurrences(of: "_", with: " ")
        }
    }
}

struct Layout: Equatable, Sendable {
    let scheme: String
    let parts: [Partition]
    var smart: String
    let builtIn: Bool?
    var map: String {
        switch scheme {
        case "FDisk_partition_scheme": return "Master Boot Record (MBR)"
        case "GUID_partition_scheme": return "GUID (GPT)"
        case "Apple_partition_scheme": return "Apple Partition Map (APM)"
        default: return scheme.isEmpty ? "—" : scheme.replacingOccurrences(of: "_", with: " ")
        }
    }
    func outside(_ size: Int64) -> Int64? {
        var rest = size
        guard !parts.isEmpty else { return nil }
        for part in parts {
            guard part.bytes > 0, part.bytes <= rest else { return nil }
            rest -= part.bytes
        }
        return rest
    }
    var formatted: Bool {
        scheme == "FDisk_partition_scheme" && parts.count == 1 && parts[0].type == "FAT32"
            && parts[0].bytes > 0 && parts[0].name == "SDCARD"
    }
}

enum DiskTool {
    typealias Row = [String: Any]
    private struct AccessDenied: LocalizedError {
        let detail: String
        var errorDescription: String? { detail }
    }

    static func command(_ args: [String]) throws -> Data {
        try run("/usr/sbin/diskutil", args)
    }

    private static func run(_ executable: String, _ args: [String]) throws -> Data {
        let task = Process(), pipe = Pipe()
        task.executableURL = URL(fileURLWithPath: executable)
        task.arguments = args
        task.environment = ["PATH":"/usr/bin:/bin:/usr/sbin:/sbin","LC_ALL":"C","LANG":"C"]
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = pipe
        task.standardError = args.contains("-plist") ? FileHandle.nullDevice : pipe
        try task.run()
        // A running eraseDisk must finish, including when launched through authorization.
        let seconds = args.contains("-plist") ? (args.first == "info" ? 4 : 20) :
            (["mount","eject"].contains(args.first ?? "") ? 90 : 0)
        let timer = DispatchSource.makeTimerSource(queue:DispatchQueue.global())
        if seconds > 0 {
            timer.schedule(deadline:.now() + .seconds(seconds))
            timer.setEventHandler {
                guard task.isRunning else { return }
                task.terminate()
                DispatchQueue.global().asyncAfter(deadline:.now()+2) {
                    if task.isRunning { kill(task.processIdentifier,SIGKILL) }
                }
            }
        }
        timer.resume()
        defer { timer.cancel() }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        guard task.terminationStatus == 0 else {
            if seconds > 0 && task.terminationReason == .uncaughtSignal {
                throw Failure("Časový limit operácie vypršal.")
            }
            let message = String(decoding:data.suffix(1200), as:UTF8.self)
            let lower = message.lowercased()
            let denied = ["permission denied","not permitted","not authorized","insufficient privileges",
                          "requires a higher level of authorization","required level of access","ownership of the affected disk is required",
                          "not enough privileges","not have permission","not have authorization","nemáte oprávnenie"]
            if args.first == "eraseDisk", denied.contains(where:{ lower.contains($0) }),
               !["creating the partition","formatting ","writing partition","erasing blocks"].contains(where:{ lower.contains($0) }) {
                throw AccessDenied(detail:message)
            }
            throw Failure("\(executable) \(args.first ?? "") (\(task.terminationStatus)) " + message)
        }
        return data
    }

    static func plist(_ args: [String]) throws -> Row {
        guard let row = try PropertyListSerialization.propertyList(from: command(args), format: nil) as? Row
        else { throw Failure("diskutil • plist") }
        return row
    }

    static func parse(_ bsd: String, list: Row, info: Row) throws -> Layout {
        guard let rows = list["AllDisksAndPartitions"] as? [Row],
              let row = rows.first(where: { $0["DeviceIdentifier"] as? String == bsd }),
              info["DeviceIdentifier"] as? String == bsd else { throw Failure("Neznámy disk • \(bsd)") }
        let parts = try (row["Partitions"] as? [Row] ?? []).map { part -> Partition in
            guard let id = part["DeviceIdentifier"] as? String,
                  id.range(of: "^\(bsd)s[0-9]+$", options: .regularExpression) != nil
            else { throw Failure("Neznámy oddiel • \(bsd)") }
            let name = part["VolumeName"] as? String ?? ""
            return Partition(id: id, name: name.isEmpty ? id : name, kind: part["Content"] as? String ?? "",
                             bytes: (part["Size"] as? NSNumber)?.int64Value ?? 0)
        }
        return Layout(scheme: row["Content"] as? String ?? "", parts: parts,
                      smart: info["SMARTStatus"] as? String ?? "—", builtIn: info["Internal"] as? Bool)
    }

    // Reading the map must work even when all volumes have been unmounted.
    static func layout(_ card: Card) throws -> Layout {
        guard let session = DASessionCreate(nil),
              let disk = try? card.resolve(session),
              let description = DADiskCopyDescription(disk) as NSDictionary?
        else { throw Failure("Disk Arbitration • \(card.bsd)") }
        let location = description[kDADiskDescriptionDeviceInternalKey] as? Bool
        let scheme = description[kDADiskDescriptionMediaContentKey] as? String ?? ""
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOMedia"), &iterator) == KERN_SUCCESS
        else { throw Failure("IOKit • \(card.bsd)") }
        defer { IOObjectRelease(iterator) }
        var parts: [Partition] = []
        while true {
            let item = IOIteratorNext(iterator)
            guard item != 0 else { break }
            defer { IOObjectRelease(item) }
            guard let part = DADiskCreateFromIOMedia(nil, session, item),
                  let data = DADiskCopyDescription(part) as NSDictionary?,
                  let id = data[kDADiskDescriptionMediaBSDNameKey] as? String,
                  id.range(of: "^\(card.bsd)s[0-9]+$", options:.regularExpression) != nil else { continue }
            let name = data[kDADiskDescriptionVolumeNameKey] as? String ?? ""
            let kind = data[kDADiskDescriptionMediaContentKey] as? String ?? ""
            parts.append(Partition(id:id, name:name.isEmpty ? id : name, kind:kind,
                                   bytes:(data[kDADiskDescriptionMediaSizeKey] as? NSNumber)?.int64Value ?? 0))
        }
        _ = try card.resolve(session)
        parts.sort { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
        let media = DADiskCopyIOMedia(disk)
        var smart = "—"
        if media != 0 {
            defer { IOObjectRelease(media) }
            if let supported = IORegistryEntrySearchCFProperty(media, kIOServicePlane, "SMART Capable" as CFString, nil,
                    IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents)) as? Bool, !supported {
                smart = "Not Supported"
            }
        }
        return Layout(scheme:scheme, parts:parts, smart:smart, builtIn:location)
    }

    static func smartStatus(_ card: Card) -> String? {
        guard let data = try? plist(["info","-plist","/dev/" + card.bsd]),
              data["DeviceIdentifier"] as? String == card.bsd,
              let session = DASessionCreate(nil), (try? card.resolve(session)) != nil else { return nil }
        return data["SMARTStatus"] as? String
    }

    static func whole(_ device: String) throws -> String {
        guard device.range(of: #"^disk[0-9]+(s[0-9]+)*$"#, options: .regularExpression) != nil
        else { throw Failure("Neznáme zariadenie • \(device)") }
        return "disk" + device.dropFirst(4).prefix(while: { $0.isNumber })
    }

    static func stores(_ device: String, rows: [Row], physical: Set<String>) throws -> Set<String> {
        let parent = try whole(device)
        if physical.contains(parent) { return [parent] }
        guard let row = rows.first(where: { $0["DeviceIdentifier"] as? String == parent }),
              let stores = row["APFSPhysicalStores"] as? [Row], !stores.isEmpty
        else { throw Failure("Nemožno overiť fyzický disk • \(device)") }
        return try Set(stores.map {
            let disk = try whole($0["DeviceIdentifier"] as? String ?? "")
            guard physical.contains(disk) else { throw Failure("Neznámy fyzický disk • \(disk)") }
            return disk
        })
    }

    // Reject external boot media and files on the target, including synthesized APFS volumes.
    static func protect(_ card: Card, file: URL?) throws {
        let physical = Set(try plist(["list","-plist","physical"])["WholeDisks"] as? [String] ?? [])
        guard physical.contains(card.bsd),
              let rows = try plist(["list","-plist"])["AllDisksAndPartitions"] as? [Row]
        else { throw Failure("Nie je možné overiť bezpečný prístup ku karte.") }
        var references = ["/", "/System/Volumes/Data"]
        if let file { references.append(file.path) }
        for reference in references {
            var fs = statfs()
            guard statfs(reference, &fs) == 0 else { throw Failure.posix("statfs") }
            let path = withUnsafeBytes(of: &fs.f_mntfromname) { String(cString: $0.baseAddress!.assumingMemoryBound(to: CChar.self)) }
            guard path.hasPrefix("/dev/disk") else { throw Failure("Vyber lokálny disk.") }
            let id = String(path.dropFirst(5))
            guard try !stores(id, rows: rows, physical: physical).contains(card.bsd)
            else { throw Failure("Karta obsahuje systém alebo vybraný súbor.") }
        }
        guard let session = DASessionCreate(nil) else { throw Failure("Disk Arbitration") }
        _ = try card.resolve(session)
    }

    // Only the fixed FAT32 operation may be elevated. Recheck the registry identity
    // inside the privileged command AFTER the user responds to the system dialog.
    private static func authorizedFormat(_ card: Card) throws -> Data {
        guard card.writable, card.bsd.range(of:#"\Adisk[1-9][0-9]*\z"#,options:.regularExpression) != nil
        else { throw Failure("Neplatný disk") }
        let registryID = String(card.id,radix:16)
        let script = """
        set -eu
        /usr/sbin/ioreg -r -c IOMedia -d 1 -l -w 0 | /usr/bin/awk '
        /^\\+-o / { matching = index($0, ", id 0x\(registryID),") != 0 }
        matching && $1 == "\\"BSD" && $2 == "Name\\"" && $4 == "\\"\(card.bsd)\\"" { found++ }
        END { exit (found == 1 ? 0 : 1) }' || exit 77
        exec /usr/sbin/diskutil eraseDisk -noEFI FAT32 SDCARD MBRFormat /dev/\(card.bsd)
        """
        let wrapper = """
        on run argv
            with timeout of 604800 seconds
                do shell script (item 1 of argv) with administrator privileges
            end timeout
        end run
        """
        return try run("/usr/bin/osascript",["-e",wrapper,script])
    }

    static func format(_ card: Card, session: DASession) throws -> Bool {
        guard card.writable else { throw Failure("Iba na čítanie") }
        try protect(card, file: nil)
        _ = try card.resolve(session)
        try Task.checkCancellation()
        let partition = try formatAndCheck(card.bsd, execute: { args in
            do { return try command(args) }
            catch is AccessDenied {
                guard args.first == "eraseDisk" else { throw Failure("Neplatný disk") }
                try protect(card,file:nil)
                _ = try card.resolve(session)
                try Task.checkCancellation()
                return try authorizedFormat(card)
            }
        }, revalidate: {
            _ = try card.resolve(session)
        })
        if let volume = DADiskCreateFromBSDName(nil, session, partition),
           let metadata = DADiskCopyDescription(volume) as NSDictionary?,
           metadata[kDADiskDescriptionVolumePathKey] != nil { return true }
        _ = try card.resolve(session)
        return (try? command(["mount",partition])) != nil
    }

    static func formatAndCheck(_ bsd: String, execute: ([String]) throws -> Data,
                               revalidate: () throws -> Void) throws -> String {
        guard bsd.range(of: #"^disk[1-9][0-9]*$"#, options: .regularExpression) != nil
        else { throw Failure("Neplatný disk") }
        try revalidate()
        _ = try execute(["eraseDisk","-noEFI","FAT32","SDCARD","MBRFormat",bsd])
        try revalidate()
        let data = try execute(["list","-plist",bsd])
        guard let list = try PropertyListSerialization.propertyList(from:data, format:nil) as? Row else { throw Failure("MBR") }
        let result = try parse(bsd, list:list, info:["DeviceIdentifier":bsd])
        guard result.formatted else { throw Failure("Výsledok formátovania MBR/FAT32 nemožno potvrdiť.") }
        return result.parts[0].id
    }
}
