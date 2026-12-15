import SwiftUI
import UserNotifications

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    static weak var model: Model?
    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
    }
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
        willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner,.sound])
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let m = Self.model, m.busy else { return .terminateNow }
        m.requestClose(quit:true)
        return .terminateCancel
    }
}

// Forward SwiftUI window events, intercept only close requests during an active transfer.
@MainActor
final class CloseGuard: NSObject, NSWindowDelegate {
    weak var original: NSWindowDelegate?
    weak var model: Model?
    weak var window: NSWindow?
    func attach(_ window: NSWindow, model: Model) {
        guard window.delegate !== self else { return }
        original = window.delegate
        self.window = window
        self.model = model
        window.delegate = self
    }
    override func responds(to selector: Selector!) -> Bool {
        super.responds(to:selector) || original?.responds(to:selector) == true
    }
    override func forwardingTarget(for selector: Selector!) -> Any? { original }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard let model, model.busy else { return original?.windowShouldClose?(sender) ?? true }
        model.requestClose(quit:false)
        return false
    }
}

struct WindowHook: NSViewRepresentable {
    let model: Model
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            if let window = view.window { model.closeGuard.attach(window, model:model) }
        }
        return view
    }
    func updateNSView(_ view:NSView, context:Context) {}
}

extension Model {
    var scheme: ColorScheme? { appearance == "dark" ? .dark : appearance == "light" ? .light : nil }
    func requestClose(quit: Bool) {
        guard busy else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        let blocked = action == .format && step == .progress
        alert.messageText = blocked ? t("Prebieha formátovanie","Formatting in progress") :
            t("Zastaviť operáciu a zavrieť aplikáciu?", "Stop the operation and close the app?")
        alert.informativeText = blocked ? t("Počkaj na dokončenie formátovania.","Wait for formatting to finish.") :
            (action == .restore && step == .progress ? t("Karta môže zostať neúplná.", "The card may be left incomplete.") :
                t("Aplikácia počká na zastavenie operácie.","The app will wait for the operation to stop."))
        alert.addButton(withTitle:t("Pokračovať","Continue"))
        if !blocked { alert.addButton(withTitle:t("Zastaviť a zavrieť","Stop and close")) }
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        closeAfter = quit
        if busy { cancel() } else { finishClose() }
    }
    func finishClose() {
        guard let quit = closeAfter else { return }
        closeAfter = nil
        DispatchQueue.main.async { [weak self] in
            if quit { NSApp.terminate(nil) } else { self?.closeGuard.window?.performClose(nil) }
        }
    }

    func permission() async -> Bool {
        let center = UNUserNotificationCenter.current()
        do {
            let allowed = try await center.requestAuthorization(options:[.alert,.sound])
            notificationDenied = !allowed
            return allowed
        } catch { notificationDenied = true; record(error.localizedDescription); return false }
    }
    func notifyResult() {
        guard notifications, !cancelled else { return }
        let content = UNMutableNotificationContent()
        content.title = title(action) + " • " + phase
        content.body = finished ? note : t("Podrobnosti nájdeš v protokole.", "See the log for details.")
        content.sound = .default
        let request = UNNotificationRequest(identifier:UUID().uuidString, content:content, trigger:nil)
        Task {
            guard await permission(), notifications else { return }
            do { try await UNUserNotificationCenter.current().add(request) }
            catch { record(error.localizedDescription) }
        }
    }
    func chooseFolder(cleanup: Bool) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.directoryURL = backupDirectory
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if !cleanup { backupDirectory = url; return }
        do {
            let items = try PartialFile.find(in:url)
            let prompt = NSAlert()
            prompt.messageText = t("Nedokončené zálohy","Incomplete backups") + " • \(items.count)"
            prompt.informativeText = items.isEmpty ? t("Žiadne neaktívne súbory PiMac Imager.", "No inactive PiMac Imager files.") :
                url.path + "\n\n" + items.prefix(6).map { $0.url.lastPathComponent + "  " + sizeString($0.stamp.length) }.joined(separator:"\n") +
                (items.count > 6 ? "\n…" : "")
            prompt.addButton(withTitle:items.isEmpty ? "OK" : t("Ponechať","Keep"))
            if !items.isEmpty { prompt.addButton(withTitle:t("Presunúť všetky do koša","Move all to Trash")) }
            if prompt.runModal() == .alertSecondButtonReturn { for item in items { try item.trash() } }
        } catch { NSAlert(error:error).runModal() }
    }
}

struct Preferences: View {
    @ObservedObject var m: Model
    private func t(_ sk:String,_ en:String) -> String { m.t(sk,en) }
    var body: some View {
        Form {
            Section(t("Rozhranie","Interface")) {
                Picker(t("Vzhľad","Appearance"),selection:$m.appearance) {
                    Text(t("Systémový","System")).tag("system")
                    Text(t("Svetlý","Light")).tag("light")
                    Text(t("Tmavý","Dark")).tag("dark")
                }.pickerStyle(.segmented)
                Picker(t("Jazyk","Language"),selection:$m.english) {
                    Text("Slovenčina").tag(false)
                    Text("English").tag(true)
                }
                Toggle(t("Oznámenie po dokončení","Notify when finished"),isOn:$m.notifications)
                    .onChange(of:m.notifications) { if m.notifications { Task { _ = await m.permission() } } }
                if m.notifications && m.notificationDenied {
                    Text(t("Povoľ oznámenia v nastaveniach macOS.", "Allow notifications in macOS Settings.")).foregroundStyle(.secondary)
                }
            }
            Section(t("Predvoľby novej zálohy","New backup defaults")) {
                Toggle(t("Kompresia gzip","Compress with gzip"),isOn:$m.defaultGzip)
                Toggle(t("Overenie SHA-256","Verify with SHA-256"),isOn:$m.defaultVerify)
                HStack {
                    Text(m.backupDirectory.path).lineLimit(1).truncationMode(.middle).help(m.backupDirectory.path)
                    Spacer()
                    Button(t("Vybrať priečinok…","Choose folder…")) { m.chooseFolder(cleanup:false) }
                }
            }
            Section(t("Prístup k SD karte", "SD card access")) {
                Text(t("PiMac Imager požiada o prístup cez systémový nástroj authopen iba vtedy, keď macOS nepovolí priame čítanie z SD karty alebo zápis na ňu. Vtedy ťa môže macOS požiadať o autorizáciu.",
                       "PiMac Imager requests access through the system tool authopen only when macOS denies direct read or write access to the SD card. macOS may then ask you to authorize access."))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Section(t("Údržba","Maintenance")) {
                Toggle(t("Ukladať protokoly operácií","Save operation logs"),isOn:$m.saveLogs)
                Button(t("Otvoriť protokoly","Open logs")) {
                    do {
                        try FileManager.default.createDirectory(at:OperationLog.directory,withIntermediateDirectories:true)
                        NSWorkspace.shared.open(OperationLog.directory)
                    } catch { NSAlert(error:error).runModal() }
                }
                Button(t("Skontrolovať priečinok so súbormi .partial…","Check folder for .partial files…")) { m.chooseFolder(cleanup:true) }
            }
        }.formStyle(.grouped).frame(width:530,height:570).disabled(m.busy)
            .preferredColorScheme(m.scheme)
    }
}
