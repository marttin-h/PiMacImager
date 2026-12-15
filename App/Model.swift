import SwiftUI
import UniformTypeIdentifiers
import DiskArbitration

enum BuildVersion {
    static let current = Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "dev"
}

struct TransferRecord: Codable, Identifiable {
    let id: UUID
    let completed: Date
    let isBackup: Bool
    let card: String
    let filename: String
    let megabytesPerSecond: Double

    private static let key = "transferHistory.v1"

    static func load() -> [TransferRecord] {
        guard let data = UserDefaults.standard.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([TransferRecord].self, from: data)) ?? []
    }

    static func save(_ records: [TransferRecord]) throws {
        UserDefaults.standard.set(try JSONEncoder().encode(records), forKey: key)
    }
}

enum Step { case home, preview, disk, file, review, progress }

@MainActor
final class Model: ObservableObject {
    let closeGuard = CloseGuard()
    var closeAfter: Bool?
    private var journal: OperationLog?
    @Published var notificationDenied = false
    @Published var appearance = UserDefaults.standard.string(forKey:"appearance") ?? "system" {
        didSet { UserDefaults.standard.set(appearance,forKey:"appearance") }
    }
    @Published var backupDirectory = UserDefaults.standard.url(forKey:"folder") ?? FileManager.default.urls(for:.downloadsDirectory,in:.userDomainMask)[0] {
        didSet { UserDefaults.standard.set(backupDirectory,forKey:"folder") }
    }
    @Published var saveLogs = UserDefaults.standard.object(forKey:"logs") as? Bool ?? true {
        didSet { UserDefaults.standard.set(saveLogs,forKey:"logs") }
    }
    @Published var notifications = UserDefaults.standard.object(forKey:"notifications") as? Bool ?? true {
        didSet { UserDefaults.standard.set(notifications,forKey:"notifications") }
    }
    @Published var defaultGzip = UserDefaults.standard.bool(forKey:"defaultGzip") {
        didSet { UserDefaults.standard.set(defaultGzip,forKey:"defaultGzip") }
    }
    @Published var defaultVerify = UserDefaults.standard.bool(forKey:"defaultVerify") {
        didSet { UserDefaults.standard.set(defaultVerify,forKey:"defaultVerify") }
    }
    @Published var dropping = false
    @Published var replace: FileStamp?
    @Published var logs = false
    @Published var showHistory = false
    @Published private(set) var history = TransferRecord.load()
    @Published var askRestore = false
    @Published var askCancel = false
    @Published var english = UserDefaults.standard.bool(forKey: "english") {
        didSet { UserDefaults.standard.set(english, forKey: "english") }
    }
    @Published var step = Step.home
    @Published var action = Operation.backup
    @Published var cards: [Card] = []
    @Published var selected: Card?
    @Published var verifiedCard: Card?
    @Published var layout: Layout?
    @Published var layoutError = ""
    @Published var log: [String] = []
    @Published var busy = false
    @Published var file: URL?
    @Published var gzip = false
    @Published var verify = false
    @Published var confirmed = false
    @Published var image: ImageInfo?
    @Published var issue = ""
    @Published var phase = ""
    @Published var note = ""
    @Published var done: Int64 = 0
    @Published var total: Int64 = 0
    struct SpeedSample {
        let seconds: Double
        let megabytesPerSecond: Double
    }
    @Published private(set) var transferSpeeds: [SpeedSample] = []
    private var sampleInterval = 1.0
    @Published var speed = 0.0
    @Published var stopping = false
    @Published var cancelled = false
    @Published var finished = false
    private var folder: FileStamp?
    private var watcher: Watcher?
    private var update: Task<Void,Never>?
    private var detail: Task<Void,Never>?
    private var cancelWork: (() -> Void)?
    private var since: Date?
    private var checking = false
    private var token = UUID()

    private var selectionToken = UUID()
    var canContinue: Bool {
        guard !busy, let selected, cards.contains(selected), !action.writing || selected.writable else { return false }
        switch step {
        case .disk: return selected == verifiedCard
        case .file: return file != nil
        case .review: return (!action.destructive && replace == nil) || confirmed
        default: return false
        }
    }
    func t(_ sk: String, _ en: String) -> String { english ? en : sk }
    func title(_ op: Operation) -> String {
        switch op {
        case .backup: return t("Záloha SD karty", "Back up SD card")
        case .restore: return t("Obraz na SD kartu", "Restore to SD card")
        case .format: return t("Formátovanie FAT32", "Format as FAT32")
        case .read: return t("Test čítania", "Test reading")
        case .access: return t("Prístup na zápis", "Test write access")
        }
    }
    func record(_ text: String) {
        let line = Date().formatted(date:.omitted,time:.standard) + "  " + Messages.localized(text, english: true)
        log.append(line)
        do { try journal?.append(line) }
        catch { journal = nil; log.append(Messages.localized(error.localizedDescription, english: true)) }
    }

    func start() {
        guard watcher == nil else { return }
        let os = ProcessInfo.processInfo.operatingSystemVersion
        record("macOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion) • PiMac Imager " + BuildVersion.current)
        watcher = Watcher { [weak self] in
            guard let self else { return }
            self.update?.cancel()
            self.update = Task {
                try? await Task.sleep(for: .milliseconds(350))
                if !Task.isCancelled { self.scan() }
            }
        }
    }

    func scan(manual: Bool = false) {
        guard step != .home, step != .preview else { return }
        if watcher == nil { start() }
        guard let watcher else { issue = t("Disk Arbitration nie je dostupný.", "Disk Arbitration is unavailable."); return }
        do {
            let found = try watcher.list()
            if found != cards || manual { record("Disk Arbitration • \(found.count)") }
            cards = found
        } catch { cards = []; record(error.localizedDescription) }
        if busy && step == .progress { return } // device may disappear during eject
        if let selected, !cards.contains(selected), step != .progress {
            cancelWork?()
            collapse()
            clearFile()
            if step != .home { step = .disk }
            issue = t("Karta sa zmenila alebo odpojila. Vyber ju znova.", "Card changed or disconnected. Select it again.")
            record(issue)
        }
        if manual, step == .disk, let selected { choose(selected); return }
        if step == .disk && selected != nil { loadLayout() }
    }

    func loadLayout() {
        detail?.cancel()
        layout = nil
        layoutError = ""
        guard let card = selected else { return }
        detail = Task {
            let result = await Task.detached { try DiskTool.layout(card) }.result
            guard !Task.isCancelled, card == selected else { return }
            do {
                layout = try result.get()
                if step == .disk, layout?.smart == "—" {
                    let status = await Task.detached { DiskTool.smartStatus(card) }.value
                    if !Task.isCancelled, selected == card, let status { layout?.smart = status }
                }
            }
            catch { layoutError = error.localizedDescription; record(layoutError) }
        }
    }

    func clearFile() {
        file = nil; folder = nil; replace = nil; image = nil; confirmed = false; issue = ""
    }
    func collapse() {
        selectionToken = UUID()
        detail?.cancel()
        layout = nil; layoutError = ""
        selected = nil; verifiedCard = nil
        issue = ""; confirmed = false
        if action != .restore { clearFile() }
    }

    func toggle(_ card: Card) {
        guard step == .disk, !busy else { return }
        if selected == card { collapse() }
        else { choose(card) }
    }

    private func choose(_ card: Card) {
        selectionToken = UUID()
        let current = selectionToken
        if action != .restore { clearFile() }
        issue = ""; confirmed = false
        selected = card
        verifiedCard = nil
        loadLayout()
        Task {
            let result = await Task.detached { try DiskTool.protect(card, file: nil) }.result
            guard selectionToken == current, selected == card, step == .disk else { return }
            do { try result.get(); verifiedCard = card; record("✓ \(card.bsd) • Physical disk checked") }
            catch { issue = error.localizedDescription; record(issue) }
        }
    }
    func select(_ op: Operation) {
        collapse()
        clearFile()
        action = op
        gzip = defaultGzip; verify = defaultVerify
        step = .disk
        scan()
    }
    func home() {
        guard !busy else { return }
        collapse()
        clearFile()
        cards = []
        step = .home
    }
    func back() {
        guard !busy else { return }
        issue = ""; confirmed = false
        switch step {
        case .file: step = .disk
        case .review: step = action == .format || action == .read || action == .access ? .disk : .file
        default: home()
        }
    }

    func browse() {
        let panel: NSSavePanel
        if action == .backup {
            let save = NSSavePanel()
            let date = DateFormatter()
            date.locale = Locale(identifier:"en_US_POSIX")
            date.dateFormat = "yyyy-MM-dd_HH-mm-ss"
            save.nameFieldStringValue = "RaspberryPi-\(date.string(from:Date())).img" + (gzip ? ".gz" : "")
            save.directoryURL = backupDirectory
            save.title = t("Uložiť zálohu SD karty", "Save SD card backup")
            panel = save
        } else {
            let open = NSOpenPanel()
            open.allowedContentTypes = ["img","gz"].compactMap { UTType(filenameExtension: $0) }
            open.title = t("Vyber obraz karty", "Select card image")
            panel = open
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if action == .backup, step == .file {
            clearFile()
            file = BackupFiles.named(url,gzip:gzip)
        } else if action == .restore { accept(url) }
    }

    var acceptsDrop: Bool {
        !busy && (step == .home || step == .preview || (action == .restore && (step == .file || step == .disk)))
    }

    func accept(_ url: URL) {
        guard acceptsDrop else { return }
        let name = url.lastPathComponent.lowercased()
        guard url.isFileURL, name.hasSuffix(".img") || name.hasSuffix(".img.gz") else {
            issue = t("Vyber súbor .img alebo .img.gz.","Choose an .img or .img.gz file.")
            return
        }
        let standalone = step == .home || step == .preview
        clearFile()
        action = .restore
        file = url
        if standalone {
            step = .preview
            inspect(nil,url)
        } else if step == .file, let card = selected { inspect(card,url) }
    }

    func previewFile() {
        guard !busy else { return }
        action = .restore
        browse()
    }

    func next() {
        guard canContinue, let card = selected else { return }
        issue = ""
        switch step {
        case .disk: step = action == .backup || action == .restore ? .file : .review
        case .file: if let file { inspect(card, file) }
        case .review: begin(card)
        default: break
        }
    }

    private func reset() {
        token = UUID()
        stopping = false; finished = false; cancelled = false
        transferSpeeds = []
        sampleInterval = 1
        busy = true; total = 0; done = 0; speed = 0
        checking = false; note = ""; since = nil
    }
    private func end() {
        token = UUID()
        busy = false; stopping = false; askCancel = false; cancelWork = nil
        finishClose()
    }
    func cancel() {
        guard let cancelWork else { return }
        stopping = true
        phase = t("Zastavujem… Zruš aj prípadný systémový dialóg.", "Stopping… Dismiss any authorization prompt.")
        cancelWork()
    }

    private func inspect(_ card: Card?, _ url: URL) {
        reset()
        let op = action, key = token, cached = image
        phase = t("Kontrolujem súbor a disk…", "Checking file and disk…")
        Task {
            defer { end() }
            let work = Task.detached(priority: .userInitiated) { [self] () throws -> (ImageInfo?, FileStamp?, FileStamp?) in
                if let card { try DiskTool.protect(card, file: op == .backup ? url.deletingLastPathComponent() : url) }
                try Task.checkCancellation()
                if op == .backup, let card {
                    let old = try BackupFiles.snapshot(url)
                    let dir = try Transfer.destination(url, bytes: card.bytes, replace:old)
                    defer { close(dir) }
                    try BackupFiles.probe(dir)
                    return (nil, try FileStamp(dir, directory: true), old)
                }
                if let cached, let card, cached.url == url, cached.block == card.block, cached.bytes <= card.bytes {
                    let fd = try FileStamp.openImage(url)
                    defer { close(fd) }
                    try cached.check(fd)
                    return (cached,nil,nil)
                }
                let checked = try Images.inspect(url, capacity: card?.bytes ?? Int64.max, block: card?.block ?? 0) { bytes in
                    DispatchQueue.main.async { if self.token == key { self.done = bytes } }
                }
                return (checked, nil, nil)
            }
            cancelWork = { work.cancel() }
            do {
                let result = try await work.value
                if stopping { throw CancellationError() }
                guard selected == card, step == (card == nil ? .preview : .file) else { return }
                (image, folder, replace) = result
                if let image { record("SHA-256 • IMG • \(image.digest)") }
                confirmed = false; if card != nil { step = .review }
            } catch is CancellationError { if card == nil { step = .home; clearFile() } }
            catch let leftover as IncompleteBackup {
                issue = leftover.localizedDescription
                record(issue)
                guard step == .file, selected == card, !stopping else { return }
                let alert = NSAlert()
                alert.messageText = issue
                alert.informativeText = leftover.file.url.path + "\n\n" + t(
                    "Zvoľ iný názov alebo presuň nedokončenú zálohu do koša. Potom stlač Ďalej.",
                    "Choose another name or move the incomplete backup to Trash. Then click Next.")
                alert.addButton(withTitle:t("Ponechať","Keep"))
                alert.addButton(withTitle:t("Presunúť do koša","Move to Trash"))
                if alert.runModal() == .alertSecondButtonReturn {
                    do { try leftover.file.trash(); issue = "" }
                    catch { issue = error.localizedDescription; record(issue) }
                }
            }
            catch { issue = error.localizedDescription; record(issue) }
        }
    }

    private func report(_ bytes: Int64, verifying: Bool, key: UUID) {
        guard token == key, !stopping else { return }
        if verifying != checking || since == nil {
            since = Date(); checking = verifying
            phase = verifying ? t("Overujem zálohu • SHA-256", "Verifying backup • SHA-256") :
                action == .backup ? t("Prebieha zálohovanie, čakajte.", "Backup in progress, please wait.") : title(action)
        }
        done = bytes
        guard let since else { return }
        let elapsed = Date().timeIntervalSince(since)
        speed = elapsed >= 0.5 ? Double(bytes) / elapsed : 0
        guard action == .backup || action == .restore, !verifying, speed > 0 else { return }
        if let last = transferSpeeds.last, elapsed - last.seconds < sampleInterval, bytes != total { return }
        // Keep the full time span while limiting chart work on long backups.
        if transferSpeeds.count >= 600 {
            transferSpeeds = stride(from: 0, to: transferSpeeds.count, by: 2).map { transferSpeeds[$0] }
            sampleInterval *= 2
        }
        transferSpeeds.append(SpeedSample(seconds: elapsed, megabytesPerSecond: speed / 1_000_000))
    }

    private func begin(_ card: Card) {
        guard let watcher else { return }
        let plan = Plan(action: action, card: card, file: file, image: image, verify: verify,
                        confirmed: confirmed, folder: folder, replace: replace)
        reset()
        let key = token
        step = .progress
        if saveLogs {
            do { journal = try OperationLog(action) } catch { record(error.localizedDescription) }
        }

        detail?.cancel()
        if action == .backup { total = card.bytes }
        if let image { total = image.bytes }
        phase = t("Kontrolujem kartu…", "Checking card…")
        record("\(plan.action.rawValue) • \(card.name) • \(card.bsd) • \(card.bytes) B")
        Task {
            let activity = (plan.action == .backup || plan.action == .restore)
                ? ProcessInfo.processInfo.beginActivity(options:[.userInitiated, .idleSystemSleepDisabled],
                    reason:"PiMac Imager • SD " + plan.action.rawValue) : nil
            defer {
                if let activity { ProcessInfo.processInfo.endActivity(activity) }
                journal = nil; notifyResult(); end(); scan()
            }
            do {
                let check = Task.detached { try plan.preflight() }
                cancelWork = { check.cancel() }
                try await check.value
                if stopping { throw CancellationError() }
                phase = t("Odpájam oddiely karty…", "Unmounting partitions…")
                try await watcher.unmount(card)
                if stopping { throw CancellationError() }
                phase = action == .format ? t("Formátujem kartu… Potvrď prípadnú žiadosť macOS.", "Formatting card… Approve any macOS prompt.") :
                    t("Čakám na prístup ku karte…", "Waiting for card access…")
                let work = Task.detached(priority: .userInitiated) { [self] in
                    var start: TimeInterval?
                    var average: Double?
                    let mounted = try Transfer.run(plan, log: { line in
                        DispatchQueue.main.async { self.record(line) }
                    }, progress: { n, verifying in
                        // Measure on the transfer thread, excluding verification and UI delays.
                        if !verifying {
                            let now = ProcessInfo.processInfo.systemUptime
                            if n == 0 { start = now }
                            else if let start, now > start {
                                average = Double(n) / (now - start) / 1_000_000
                            }
                        }
                        DispatchQueue.main.async { self.report(n, verifying: verifying, key: key) }
                    })
                    return (mounted, average)
                }
                cancelWork = { work.cancel() }
                let (mounted, average) = try await work.value
                cancelWork = nil
                token = UUID()
                if action == .backup || action == .restore {
                    if let file = plan.file, let average {
                        let entry = TransferRecord(id: UUID(), completed: Date(), isBackup: plan.action == .backup,
                                                   card: card.name + " • " + card.size,
                                                   filename: file.lastPathComponent, megabytesPerSecond: average)
                        history.insert(entry, at: 0)
                        do { try TransferRecord.save(history) }
                        catch { record(error.localizedDescription) }
                    }
                    done = total
                    speed = 0
                    phase = t("Vysúvam kartu…", "Ejecting card…")
                    do {
                        try await Task.detached {
                            guard let session = DASessionCreate(nil) else { throw Failure("Disk Arbitration") }
                            _ = try card.resolve(session)
                            _ = try DiskTool.command(["eject", card.bsd])
                        }.value
                        note = t("Karta bola bezpečne vysunutá.", "Card safely ejected.")
                    } catch {
                        record(error.localizedDescription)
                        note = t("Prenos skončil. Kartu vysuň ručne cez Finder.", "Transfer complete. Eject the card manually in Finder.")
                    }
                } else if action == .format {
                    note = mounted ? "SDCARD • FAT32 • MBR" : t("FAT32 je pripravený. Pripoj zväzok v Diskovej utilite.", "FAT32 ready. Mount in Disk Utility.")
                } else {
                    note = t("Test skončil bez zápisu. Na pripojenie vlož kartu znova.", "No data written. Reinsert the card to mount it.")
                }
                finished = true
                phase = t("Hotovo", "Done")
                record("Completed • " + Messages.localized(note, english: true))
            } catch {
                cancelled = error is CancellationError
                phase = cancelled ? t("Zastavené", "Cancelled") : t("Operácia zlyhala", "Operation failed")
                issue = cancelled ? "" : error.localizedDescription
                if action.destructive { note = t("Obsah karty môže byť neúplný. Pred použitím ho skontroluj.", "The card may be incomplete. Check it before use.") }
                record(cancelled ? "Cancelled" : "Operation failed • " + Messages.localized(issue, english: true))
            }
        }
    }
}
