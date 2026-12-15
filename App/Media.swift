import Foundation
import DiskArbitration
import IOKit

struct Failure: LocalizedError {
    let message: String
    init(_ text: String) { message = Messages.localized(text) }
    var errorDescription: String? { message }
    static func posix(_ step: String, _ code: Int32 = errno) -> Failure {
        Failure("\(step) – errno \(code) (\(String(cString: strerror(code))))")
    }
}

struct Card: Identifiable, Equatable, Sendable {
    let id: UInt64
    let name: String
    let bsd: String
    let bus: String
    let bytes: Int64
    let block: Int
    let writable: Bool
    var path: String { "/dev/r" + bsd }
    var size: String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .decimal) }

    static func eligible(bsd: String, bus: String, whole: Bool, removable: Bool,
                         internalDisk: Bool?, bytes: Int64, block: Int) -> Bool {
        guard whole, removable, bytes > 0, [512,1024,2048,4096].contains(block),
              bytes % Int64(block) == 0,
              bsd.range(of: #"^disk[1-9][0-9]*$"#, options: .regularExpression) != nil else { return false }
        return bus == "Secure Digital" || (bus == "USB" && internalDisk == false)
    }

    init?(_ disk: DADisk) {
        guard let d = DADiskCopyDescription(disk) as NSDictionary?,
              let bsd = d[kDADiskDescriptionMediaBSDNameKey] as? String,
              let bus = d[kDADiskDescriptionDeviceProtocolKey] as? String,
              let bytes = (d[kDADiskDescriptionMediaSizeKey] as? NSNumber)?.int64Value,
              let block = d[kDADiskDescriptionMediaBlockSizeKey] as? Int,
              Self.eligible(bsd: bsd, bus: bus, whole: d[kDADiskDescriptionMediaWholeKey] as? Bool == true,
                            removable: d[kDADiskDescriptionMediaRemovableKey] as? Bool == true,
                            internalDisk: d[kDADiskDescriptionDeviceInternalKey] as? Bool,
                            bytes: bytes, block: block) else { return nil }
        let media = DADiskCopyIOMedia(disk)
        guard media != 0 else { return nil }
        defer { IOObjectRelease(media) }
        var registryID: UInt64 = 0
        guard IORegistryEntryGetRegistryEntryID(media, &registryID) == KERN_SUCCESS else { return nil }
        id = registryID
        name = (d[kDADiskDescriptionMediaNameKey] as? String) ?? "Vymeniteľné médium"
        self.bsd = bsd
        self.bus = bus
        self.bytes = bytes
        self.block = block
        writable = d[kDADiskDescriptionMediaWritableKey] as? Bool == true
    }

    func resolve(_ session: DASession) throws -> DADisk {
        guard let disk = DADiskCreateFromBSDName(nil, session, bsd), Card(disk) == self else {
            throw Failure("Karta sa zmenila alebo odpojila. Vyber ju znova.")
        }
        return disk
    }
}

// Callbacks run on the main queue. Notifications only refresh the list, never select media.
final class Watcher {
    let session: DASession
    let refresh: () -> Void
    init?(refresh: @escaping () -> Void) {
        guard let s = DASessionCreate(nil) else { return nil }
        session = s
        self.refresh = refresh
        let context = Unmanaged.passUnretained(self).toOpaque()
        let changed: DADiskAppearedCallback = { _, ptr in
            if let ptr { Unmanaged<Watcher>.fromOpaque(ptr).takeUnretainedValue().refresh() }
        }
        DARegisterDiskAppearedCallback(s, nil, changed, context)
        DARegisterDiskDisappearedCallback(s, nil, changed, context)
        DASessionSetDispatchQueue(s, .main)
    }
    deinit { DASessionSetDispatchQueue(session, nil) }

    func list() throws -> [Card] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOMedia"), &iterator) == KERN_SUCCESS
        else { throw Failure("IOKit nedokáže načítať médiá.") }
        defer { IOObjectRelease(iterator) }
        var cards: [Card] = []
        while true {
            let item = IOIteratorNext(iterator)
            guard item != 0 else { break }
            defer { IOObjectRelease(item) }
            if let disk = DADiskCreateFromIOMedia(nil, session, item), let card = Card(disk) {
                cards.append(card)
            }
        }
        return cards.sorted { $0.bsd < $1.bsd }
    }

    func unmount(_ card: Card) async throws {
        let disk = try card.resolve(session)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void,Error>) in
            let box = Completion(continuation)
            DispatchQueue.main.asyncAfter(deadline:.now()+90) { [weak box] in
                box?.complete(Failure("Časový limit operácie vypršal."))
            }
            DADiskUnmount(disk, DADiskUnmountOptions(kDADiskUnmountOptionWhole), { _, dissenter, context in
                let result = Unmanaged<Completion>.fromOpaque(context!).takeRetainedValue()
                if let dissenter {
                    let status = DADissenterGetStatus(dissenter)
                    if UInt32(bitPattern: status) == UInt32(kDAReturnNotMounted) {
                        result.complete()
                        return
                    }
                    let reason = (DADissenterGetStatusString(dissenter) as String?) ?? "Skontroluj otvorené súbory na karte."
                    result.complete(Failure("Odpojenie zlyhalo (DA \(status)). \(reason)"))
                } else { result.complete() }
            }, Unmanaged.passRetained(box).toOpaque())
        }
    }
    private final class Completion {
        private var value: CheckedContinuation<Void, Error>?
        init(_ value: CheckedContinuation<Void, Error>) { self.value = value }
        // Both the Disk Arbitration callback and the deadline run on the main queue.
        func complete(_ error: Error? = nil) {
            guard let pending = value else { return }
            value = nil
            if let error { pending.resume(throwing:error) } else { pending.resume() }
        }
    }
}
