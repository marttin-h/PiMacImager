import Charts
import SwiftUI

@main
struct PiMac: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var model = Model()
    var body: some Scene {
        Window("PiMac Imager", id: "main") {
            Dashboard(m:model).frame(minWidth:740,minHeight:580).preferredColorScheme(model.scheme)
                .background(WindowHook(model:model)).onAppear { AppDelegate.model = model }
        }.defaultSize(width: 890, height: 665)
        Settings { Preferences(m:model) }
    }
}

extension Color {
    init(rgb value: Int) {
        self.init(red: Double(value >> 16) / 255, green: Double((value >> 8) & 255) / 255, blue: Double(value & 255) / 255)
    }
    static func adaptive(_ light:Int,_ dark:Int) -> Color {
        Color(nsColor:NSColor(name:nil) { appearance in
            let value = appearance.bestMatch(from:[.aqua,.darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed:CGFloat(value >> 16)/255, green:CGFloat((value >> 8) & 255)/255,
                           blue:CGFloat(value & 255)/255, alpha:1)
        })
    }
    static let navy = adaptive(0x182b3a,0xe9f0f7)
    static let ocean = adaptive(0x22689a,0x83c9ff)
    static let primaryButton = adaptive(0x22689a,0x216697)
    static let muted = adaptive(0x526373,0xb0becb)
    static let edge = adaptive(0xd8e1e7,0x404c59)
    static let mist = adaptive(0xeef5fa,0x263e52)
    static let surface = adaptive(0xffffff,0x232b34)
    static let canvas = adaptive(0xf4f6f8,0x151b21)
    static let danger = adaptive(0xb83a32,0xb73936)
}

extension View {
    func panel(fill: Color = .surface, border: Color = .edge) -> some View {
        background(fill, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(border))
    }
}
func sizeString(_ n: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: n, countStyle: .decimal)
}

struct ActionStyle: ButtonStyle {
    var fill: Color = .primaryButton
    var ink: Color = .white
    @Environment(\.isEnabled) var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 14, weight: .semibold)).padding(.horizontal, 18)
            .frame(height: 37).foregroundStyle(ink).background(fill, in: RoundedRectangle(cornerRadius: 7))
            .opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.42)
    }
}

private final class Hover: ObservableObject { @Published var active = false }

struct ActionCard: View {
    let direction: String
    let title: String
    let subtitle: String
    let symbol: String
    let action: () -> Void
    @StateObject private var hover = Hover()

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    if !direction.isEmpty {
                        Text(direction).font(.system(size: 27, weight: .bold)).foregroundStyle(Color.ocean)
                    } else {
                        Image(systemName: symbol).font(.title2).foregroundStyle(Color.ocean)
                        Text(title).font(.system(size: 19, weight: .bold))
                    }
                    Spacer()
                    Image(systemName: direction.isEmpty ? "chevron.right" : symbol)
                        .font(.system(size: direction.isEmpty ? 14 : 26, weight: .medium)).foregroundStyle(Color.ocean)
                }
                if !direction.isEmpty { Text(title).font(.system(size: 19, weight: .bold)) }
                Text(subtitle).font(.system(size: 14)).foregroundStyle(Color.muted)
                    .lineLimit(2, reservesSpace: !direction.isEmpty)
                    .fixedSize(horizontal: false, vertical: true)
            }.padding(.horizontal, 21).padding(.vertical, direction.isEmpty ? 21 : 29)
                .frame(maxWidth: .infinity, alignment: .leading)
                .panel(fill: hover.active ? .mist : .surface, border: hover.active ? .ocean : .edge)
                .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { hover.active = $0 }
    }
}

struct Dashboard: View {
    @ObservedObject var m: Model
    private func t(_ sk: String, _ en: String) -> String { m.t(sk,en) }

    var heading: String {
        switch m.step {
        case .preview: return t("Náhľad obrazu","Image preview")
        case .home: return t("Čo chcete urobiť?", "What would you like to do?")
        case .disk: return t("Vyber SD kartu", "Select an SD card")
        case .file: return m.action == .backup ? t("Kam uložiť zálohu?", "Where should the backup be saved?") : t("Vyberte obraz", "Select an image")
        case .review: return t("Skontroluj a potvrď operáciu", "Review and confirm")
        case .progress: return m.title(m.action)
        }
    }

    var subtitle: String {
        switch m.step {
        case .preview: return t("Obraz disku • Iba čítanie","Disk image • Read only")
        case .home: return t("Záloha a obnova Raspberry Pi SD karty", "Back up and restore Raspberry Pi SD cards")
        case .disk, .file, .review, .progress: return m.title(m.action)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 15) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 58, height: 58)
                VStack(alignment: .leading, spacing: 4) {
                    Text("PiMac Imager").font(.system(size: 25, weight: .bold)).foregroundStyle(.white)
                    Text(subtitle).foregroundStyle(Color(rgb: 0xc4d2dc))
                }
                Spacer()
                ForEach([false,true], id: \.self) { en in
                    Button(en ? "EN" : "SK") { m.english = en }
                        .buttonStyle(ActionStyle(fill: m.english == en ? Color(rgb: 0xdceedd) : .clear,
                                                 ink: m.english == en ? Color(rgb:0x182b3a) : .white))
                }.disabled(m.busy)
            }.padding(.horizontal, 28).padding(.vertical, 16).background(Color.adaptive(0x182b3a,0x101d29))
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        Text(heading).font(.system(size: 24, weight: .bold))
                        Spacer()
                        if m.step == .preview {
                            Button(t("Otvoriť iný obraz…","Open another image…"),systemImage:"folder") { m.previewFile() }
                                .disabled(m.busy).keyboardShortcut("o")
                        }
                    }
                    switch m.step {
                    case .home: home
                    case .preview:
                        if m.image == nil, let file = m.file { Text(file.lastPathComponent).font(.headline).textSelection(.enabled) }
                        if m.busy { HStack { ProgressView().controlSize(.small); Text(m.phase); Spacer(); Text(sizeString(m.done)) } }
                        if let image = m.image {
                            ImageDetail(m:m,image:image)
                            notice(t("Obraz je otvorený iba na čítanie. Na obnovu vyber kartu a potvrď zápis.",
                                     "This image is open read-only. Select a card and confirm before writing."))
                        }
                    case .disk: disks
                    case .file: files
                    case .review: review
                    case .progress: progress
                    }
                    if !m.issue.isEmpty { notice(m.issue, warning: true) }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(28)
            }.id(m.step).background(Color.canvas)
            Divider()
            footer
        }.foregroundStyle(Color.navy).tint(.ocean)
            
            .dropDestination(for:URL.self) { urls, _ in
                guard m.acceptsDrop, urls.count == 1, let url = urls.first else { return false }
                m.accept(url)
                return true
            } isTargeted: { m.dropping = $0 }
            .overlay {
                if m.dropping && m.acceptsDrop {
                    RoundedRectangle(cornerRadius:12).fill(Color.canvas.opacity(0.94))
                        .overlay(RoundedRectangle(cornerRadius:12).strokeBorder(Color.ocean,style:StrokeStyle(lineWidth:3,dash:[8,5])))
                        .overlay(Label(t("Pusti obraz .img alebo .img.gz","Drop an .img or .img.gz image"),systemImage:"arrow.down.doc").font(.title2.bold()))
                        .padding(14).allowsHitTesting(false)
                }
            }
            .sheet(isPresented: $m.showHistory) { historyView }
            .sheet(isPresented: $m.logs) { protocolView }
            .alert(m.action == .restore
                   ? t("Naozaj chcete zastaviť obnovu?", "Are you sure you want to stop the restore?")
                   : t("Zastaviť operáciu?", "Stop the operation?"), isPresented: $m.askCancel) {
                Button(t("Zastaviť","Stop"), role: .destructive) { m.cancel() }
                Button(t("Pokračovať","Continue"), role: .cancel) {}
            } message: {
                Text(m.action == .restore ? t(
                    "Ak obnovu prerušíte, na SD karte môžu zostať neúplné dáta. Karta nemusí fungovať, kým obnovu znova nespustíte a nedokončíte.",
                    "Stopping the restore may leave incomplete data on the SD card. The card may not work until you restart and complete the restore.") :
                        t("Nedokončená záloha sa neuloží.", "The incomplete backup will be discarded."))
            }
    }

    @ViewBuilder var home: some View {
        HStack(spacing: 16) {
            ActionCard(direction: "IMG → SD", title: m.title(.restore),
                       subtitle: t("Vyber alebo sem pretiahni obraz .img alebo .img.gz.", "Choose or drop an .img or .img.gz image here."),
                       symbol: "sdcard") { m.select(.restore) }
            ActionCard(direction: "SD → IMG", title: m.title(.backup),
                       subtitle: t("Uložiť celý obsah karty vrátane systému a oddielov.", "Save the entire card, including the system and partitions."),
                       symbol: "externaldrive") { m.select(.backup) }
        }
        ActionCard(direction: "", title: m.title(.format),
                   subtitle: t("Vymazať všetky oddiely a vytvoriť jeden zväzok FAT32 s tabuľkou MBR.", "Erase all partitions and create one FAT32 volume with an MBR partition table."),
                   symbol: "eraser") { m.select(.format) }
        ActionCard(direction: "", title: t("Kontrola .img", "IMG Preview"),
                   subtitle: t("Skontrolovať obraz .img alebo .img.gz a zobraziť oddiely a SHA-256.",
                               "Check an .img or .img.gz file and view its partitions and SHA-256 checksum."),
                   symbol: "doc.text.magnifyingglass") { m.previewFile() }
            .disabled(m.busy)
            .keyboardShortcut("o")


    }

    var empty: some View {
        Label(t("Vlož SD kartu. Zoznam sa aktualizuje automaticky.", "Insert an SD card. The list refreshes automatically."), systemImage: "sdcard")
            .foregroundStyle(Color.muted).padding(18).frame(maxWidth: .infinity, alignment: .leading).panel()
    }
    var refresh: some View {
        Button { m.scan(manual: true) } label: { Image(systemName: "arrow.clockwise") }
            .buttonStyle(.borderless).help(t("Obnoviť zoznam", "Refresh list"))
    }
    var choices: some View {
        VStack(spacing: 9) {
            ForEach(m.cards) { card in
                let expanded = m.selected == card
                VStack(spacing: 0) {
                    Button { m.toggle(card) } label: {
                        HStack(spacing:12) {
                            Image(systemName:expanded ? "checkmark.circle.fill" : "circle")
                            Text(card.name).fontWeight(.semibold).lineLimit(1)
                            Spacer()
                            if !card.writable { Image(systemName:"lock") }
                            Text("\(card.bsd)   •   \(card.bus)   •   \(card.size)")
                            Image(systemName:"chevron.right").font(.caption.bold())
                                .rotationEffect(.degrees(expanded ? 90 : 0))
                        }.padding(14).foregroundStyle(expanded ? .white : Color.navy)
                            .background(expanded ? Color.primaryButton : Color.surface)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                        .accessibilityValue(expanded ? t("Rozbalené","Expanded") : t("Zbalené","Collapsed"))
                        .accessibilityAddTraits(expanded ? .isSelected : [])
                    if expanded {
                        DiskDetail(m:m,card:card,compact:false,inline:true)
                            .transition(.opacity.combined(with:.move(edge:.top)))
                    }
                }.clipShape(RoundedRectangle(cornerRadius:10))
                    .overlay(RoundedRectangle(cornerRadius:10).strokeBorder(expanded ? Color.ocean : Color.edge))
                    .animation(.easeInOut(duration:0.16),value:expanded)
            }
        }
    }

    @ViewBuilder var disks: some View {
        HStack {
            Text(t("Dostupné disky", "Available disks") + " • \(m.cards.count)").foregroundStyle(Color.muted)
            Spacer()
            if m.selected != nil && m.verifiedCard == nil && m.issue.isEmpty { ProgressView().controlSize(.small) }
            if m.action == .read || m.action == .access {
                Picker("", selection: $m.action) {
                    Text(m.title(.read)).tag(Operation.read)
                    Text(m.title(.access)).tag(Operation.access)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 310)
            }
            refresh
        }
        if m.cards.isEmpty { empty } else { choices }
        if m.action == .restore, let file = m.file {
            Label(file.lastPathComponent,systemImage:"doc.fill").foregroundStyle(Color.ocean)
        }
        if !m.cards.isEmpty {
            notice(t("Skontroluj názov aj kapacitu. V zozname môžu byť aj iné vymeniteľné USB disky.",
                     "Check the name and capacity. Other removable USB drives may also appear."), warning: true)
        }
    }

    @ViewBuilder var files: some View {
        VStack(alignment: .leading, spacing: 18) {
            if m.action == .backup {
                Toggle(t("Komprimovať zálohu do .img.gz", "Compress backup to .img.gz"), isOn: $m.gzip)
                    .onChange(of: m.gzip) { m.clearFile() }
                Toggle(t("Po zálohovaní overiť uložený obraz pomocou SHA-256", "Verify the saved backup with SHA-256"), isOn: $m.verify)
            }
            HStack {
                Text(m.file?.path ?? t("Vyber súbor…", "Select a file…")).lineLimit(2).truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(11).panel(fill: .surface)
                Button(t("Vybrať…","Browse…")) { m.browse() }
                    .buttonStyle(ActionStyle(fill: Color(rgb: 0xdceedd), ink: Color(rgb: 0x2d603b)))
            }
        }.padding(20).panel().disabled(m.busy)
        if let card = m.selected {
            Text(m.action == .backup
                 ? t("Zálohované bude:", "To be backed up:")
                 : t("Obraz bude nahraný na:", "Image will be written to:"))
                .font(.title3.bold())
                .frame(maxWidth: .infinity, alignment: .leading)
            DiskDetail(m: m, card: card, compact: true)
        }
        if m.action == .restore {
            notice(t("Vyber alebo pretiahni celý obraz MBR alebo GPT (.img, .img.gz). Pred obnovou ho aplikácia prečíta a skontroluje.",
                     "Select or drop a full MBR or GPT image (.img, .img.gz). The app will read and check the entire image before restoring."))
        }
        if m.busy { HStack { ProgressView().controlSize(.small); Text(m.phase); Spacer(); Text(sizeString(m.done)) } }
    }

    func notice(_ text: String, warning: Bool = false) -> some View {
        Label(text, systemImage: warning ? "exclamationmark.triangle" : "info.circle")
            .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            .foregroundStyle(warning ? Color.adaptive(0x923f22,0xffcbab) : .navy)
            .padding(15).frame(maxWidth: .infinity, alignment: .leading)
            .background(warning ? Color.adaptive(0xfff0e8,0x493128) : Color.mist, in: RoundedRectangle(cornerRadius: 8))
    }

    var warning: String {
        switch m.action {
        case .restore: return t("Skontroluj názov aj kapacitu karty. Obraz prepíše tabuľku oddielov a pôvodné dáta. Zatvor súbory na karte a počas zápisu ju nevyberaj. Prerušená obnova môže zanechať kartu nefunkčnú. macOS môže vyžiadať autorizáciu.",
                                "Check the card name and capacity. The image overwrites the partition table and data. Close open files and keep the card connected. An interrupted restore may leave the card unusable. macOS may request authorization.")
        case .format: return t("Odstránia sa všetky oddiely vrátane bootovacieho oddielu Raspberry Pi. Vznikne jeden zväzok SDCARD (FAT32, MBR). Skontroluj kartu a zatvor otvorené súbory. macOS môže vyžiadať správcu. Po spustení operáciu nemožno zrušiť. Kartu nevyberaj.",
                               "All partitions including Raspberry Pi boot will be removed and replaced with one SDCARD volume (FAT32, MBR). Check the card and close open files. macOS may request administrator authorization. Formatting cannot be cancelled. Keep the card connected.")
        case .backup: return t("Záloha obsahuje všetky sektory vrátane voľného priestoru a môže obsahovať súkromné údaje. Zatvor súbory na karte. Oddiely sa odpoja a macOS môže vyžiadať autorizáciu. Kartu nevyberaj, kým sa nevysunie.",
                                "The backup includes all sectors, even free space, and may contain private data. Close files on the card. Volumes will be unmounted and macOS may request authorization. Keep the card connected until ejected.")
        case .access: return t("Oddiely sa odpoja. Test otvorí kartu na čítanie a zápis bez zmeny údajov.", "Partitions will be unmounted. This tests opening for writing without changing any data.")
        case .read: return t("Oddiely sa odpoja. Test prečíta prvé 4 KiB karty.", "Partitions will be unmounted. This reads the first 4 KiB.")
        }
    }

    private func backupReview(_ card: Card, file: URL) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Label(t("Zdrojová karta", "Source card"), systemImage: "sdcard")
                    .font(.title3.bold()).foregroundStyle(Color.ocean)
                Text(card.name).font(.headline)
                Text([card.bsd, card.bus, m.layout?.map].compactMap { $0 }.joined(separator: " • "))
                    .foregroundStyle(Color.muted)
                Text("\(card.size) • \(card.bytes.formatted()) B").monospacedDigit()
                DiskDetail(m: m, card: card, compact: true, inline: true, showPartitionBar: false)
                    .padding(.horizontal, -17)
            }
            .padding(18).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).panel()

            Image(systemName: "arrow.right").font(.title.bold()).foregroundStyle(Color.ocean)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 10) {
                Label(t("Súbor zálohy", "Backup file"), systemImage: "doc.zipper")
                    .font(.title3.bold()).foregroundStyle(Color.ocean)
                (Text(t("Názov zálohy: ", "Backup name: ")) + Text(file.lastPathComponent).bold())
                    .textSelection(.enabled)
                VStack(alignment: .leading, spacing: 3) {
                    Text(t("Cieľový priečinok", "Destination folder")).foregroundStyle(Color.muted)
                    Text(file.deletingLastPathComponent().path).textSelection(.enabled)
                }
                Divider()
                LabeledContent(t("Formát", "Format"), value: m.gzip ? "IMG.GZ" : "IMG")
                LabeledContent(t("Kompresia", "Compression"), value: m.gzip ? "GZIP" : t("Žiadna", "None"))
                LabeledContent(t("Overenie SHA-256", "SHA-256 verification"), value: m.verify ? t("Áno", "Yes") : t("Nie", "No"))
            }
            .padding(18).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).panel()
        }.fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder var review: some View {
        if m.action == .backup, let card = m.selected, let file = m.file {
            backupReview(card, file: file)
        } else {
            if let image = m.image {
                Text(t("Zdrojový obraz","Source image")).font(.headline)
                ImageDetail(m:m,image:image)
                Text(t("Cieľová karta","Destination card")).font(.headline)
            }
            if let card = m.selected { DiskDetail(m: m, card: card, compact: true) }
            if m.action != .restore {
                VStack(alignment: .leading, spacing: 11) {
                    LabeledContent(t("Operácia","Operation"), value: m.title(m.action)).font(.headline)
                    if m.action == .format { LabeledContent(t("Nový zväzok","New volume"), value: "SDCARD • 1 × FAT32 • MBR") }
                }.padding(18).panel()
            }
        }
        if m.action != .restore { notice(warning, warning: m.action.destructive) }
        if m.replace != nil {
            Toggle(t("Nahradiť existujúcu zálohu po úspešnom dokončení","Replace the existing backup after successful completion"), isOn:$m.confirmed).font(.headline)
        }
        if m.action.destructive {
            let confirmation = m.action == .restore
                ? t("Rozumiem, že dáta na SD karte budú nahradené dátami zo súboru.",
                    "I understand that the data on the SD card will be replaced with data from the file.")
                : t("Rozumiem, že prídem o dáta na karte", "I understand that I will lose data on") + " /dev/" + (m.selected?.bsd ?? "")
            Toggle(confirmation, isOn: $m.confirmed)
                .font(.headline)
        }
    }

    @ViewBuilder var progress: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                if m.busy && m.done == 0 { ProgressView().controlSize(.small) }
                else if !m.busy { Image(systemName: m.finished ? "checkmark.circle.fill" : "exclamationmark.circle").foregroundStyle(m.finished ? Color.green : .danger) }
                Text(m.phase).font(.title3.bold())
                Spacer()
                if let card = m.selected { Text("\(card.bsd) • \(card.size)").foregroundStyle(Color.muted) }
            }
            if m.total > 0 {
                ProgressView(value: Double(m.done), total: Double(m.total))
                HStack {
                    Text("\(Int(100 * Double(m.done) / Double(m.total))) %").font(.title.bold()).foregroundStyle(Color.ocean)
                    Text("\(sizeString(m.done)) / \(sizeString(m.total))")
                    Spacer()
                    if m.speed > 0 {
                        Text(sizeString(Int64(m.speed)) + "/s")
                        if m.busy && m.done < m.total {
                            let seconds = Int(Double(m.total - m.done) / m.speed)
                            Text(String(format: "≈ %02d:%02d",seconds / 60, seconds % 60))
                        }
                    }
                }.monospacedDigit()
            }
            if !m.note.isEmpty { notice(m.note, warning: !m.finished) }
            if m.finished && m.action == .backup, let file = m.file {
                Button(file.lastPathComponent, systemImage: "folder") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
            }
        }.padding(20).panel()
        logText.frame(height: (m.action == .backup || m.action == .restore) ? 110 : 170)
        if !m.transferSpeeds.isEmpty {
            transferSpeedChart
        }
    }

    private var transferSpeedChart: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(m.action == .restore
                 ? t("Priemerná rýchlosť obnovy (MB/s)", "Average restore speed (MB/s)")
                 : t("Priemerná rýchlosť zálohovania (MB/s)", "Average backup speed (MB/s)"))
                .font(.headline)
            Chart(m.transferSpeeds, id: \.seconds) { sample in
                LineMark(
                    x: .value(t("Čas", "Time"), sample.seconds),
                    y: .value("MB/s", sample.megabytesPerSecond)
                )
                .symbol(.circle)
                .symbolSize(m.transferSpeeds.count == 1 ? 30 : 0)
                .foregroundStyle(Color.ocean)
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 6)) { value in
                    AxisGridLine()
                    AxisValueLabel {
                        if let seconds = value.as(Double.self) {
                            Text(String(format: "%02d:%02d", Int(seconds) / 60, Int(seconds) % 60))
                        }
                    }
                }
            }
            .chartXAxisLabel(t("Čas (min:s)", "Time (min:s)"))
            .frame(height: 110)
        }.padding(14).panel()
    }

    var go: String {
        if m.step != .review { return t("Ďalej","Next") }
        switch m.action {
        case .restore: return t("Vymazať kartu a obnoviť obraz","Erase card and restore")
        case .format: return t("Vymazať a formátovať","Erase and format")
        case .backup: return t("Spustiť zálohovanie","Start backup")
        default: return t("Spustiť test","Run test")
        }
    }

    private var footerLinks: some View {
        HStack(spacing: 12) {
            SettingsLink { Label(t("Nastavenia","Settings"),systemImage:"gearshape") }.buttonStyle(.link)
            Button(t("Protokol","Log"), systemImage: "list.bullet.rectangle") { m.logs = true }.buttonStyle(.link)
            Button(t("História","History"), systemImage: "clock.arrow.circlepath") { m.showHistory = true }.buttonStyle(.link)
        }
    }

    private var historyView: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(t("História", "History")).font(.title2.bold())
            Table(m.history) {
                TableColumn(t("Dátum a čas", "Date and time")) { row in
                    Text(row.completed.formatted(date: .numeric, time: .shortened))
                }.width(min: 132, ideal: 145)
                TableColumn(t("Operácia", "Operation")) { row in
                    Text(row.isBackup ? t("Záloha", "Backup") : t("Obnova", "Restore"))
                }.width(78)
                TableColumn(t("Karta", "Card")) { row in
                    Text(row.card).help(row.card)
                }
                TableColumn(t("Súbor", "File")) { row in
                    Text(row.filename).truncationMode(.middle).help(row.filename)
                }
                TableColumn(t("Ø Čítanie (MB/s)", "Avg. read (MB/s)")) { row in
                    if row.isBackup { historySpeed(row) }
                }.width(120)
                TableColumn(t("Ø Zápis (MB/s)", "Avg. write (MB/s)")) { row in
                    if !row.isBackup { historySpeed(row) }
                }.width(120)
            }
            .overlay {
                if m.history.isEmpty {
                    Text(t("Tu sa zobrazia dokončené zálohy a obnovy.", "Completed backups and restores will appear here."))
                        .foregroundStyle(.secondary)
                }
            }
            HStack {
                Spacer()
                Button(t("Zavrieť", "Close")) { m.showHistory = false }.keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(width: 940, height: 460)
    }

    private func historySpeed(_ row: TransferRecord) -> some View {
        Text(row.megabytesPerSecond, format: .number.precision(.fractionLength(2)))
            .monospacedDigit().frame(maxWidth: .infinity, alignment: .trailing)
    }

    var footer: some View {
        HStack(spacing: 12) {
            Text("PiMac Imager  " + BuildVersion.current).font(.caption).foregroundStyle(Color.muted)
            ViewThatFits(in: .horizontal) {
                footerLinks.fixedSize()
                footerLinks.labelStyle(.iconOnly).fixedSize()
            }
            Spacer()
            if m.step == .home {
                Button(t("Diagnostika","Diagnostics"),systemImage:"stethoscope") { m.select(.read) }
                    .buttonStyle(.link)
            }
            if m.busy {
                if m.action != .format {
                    Button(t("Zrušiť","Cancel")) {
                        if m.step == .file || m.step == .preview || ![Operation.restore, .backup].contains(m.action) { m.cancel() }
                        else { m.askCancel = true }
                    }.disabled(m.stopping)
                }
            } else if m.step == .preview {
                Button(t("Späť","Back")) { m.home() }.buttonStyle(ActionStyle(fill:Color(rgb:0xef9b43),ink:Color(rgb:0x382006)))
                Button(t("Vybrať cieľovú kartu","Select destination card")) { m.collapse(); m.step = .disk; m.scan() }
                    .buttonStyle(ActionStyle()).disabled(m.image == nil)
            } else if m.step == .progress {
                Button(t("Späť na začiatok","Back to start")) { m.home() }.buttonStyle(ActionStyle())
            } else if m.step != .home {
                Button(t("Späť","Back")) { m.back() }.buttonStyle(ActionStyle(fill:Color(rgb:0xef9b43),ink:Color(rgb:0x382006)))
                Button(go) {
                    if m.step == .review && m.action == .restore {
                        m.askRestore = true
                    } else {
                        m.next()
                    }
                }
                .buttonStyle(ActionStyle(fill: m.step == .review && m.action.destructive ? .danger : .primaryButton))
                .disabled(!m.canContinue)
                .alert(t("Vymazať kartu a obnoviť obraz?", "Erase card and restore image?"), isPresented: $m.askRestore) {
                    Button(t("Zrušiť", "Cancel"), role: .cancel) {}
                    Button(go, role: .destructive) {
                        guard m.step == .review, m.action == .restore else { return }
                        m.next()
                    }
                } message: {
                    Text(warning)
                }
            }
        }.padding(.horizontal,28).frame(height: 66).background(Color.surface)
    }
    var logText: some View {
        ScrollViewReader { reader in
            ScrollView {
                Text(m.log.joined(separator: "\n")).font(.system(.callout, design:.monospaced))
                    .textSelection(.enabled).lineSpacing(4).frame(maxWidth: .infinity, alignment:.leading)
                Color.clear.frame(height:1).id("end")
            }.onChange(of: m.log.count, initial: true) { reader.scrollTo("end") }
        }.padding(14).panel()
    }
    var protocolView: some View {
        VStack(spacing: 14) {
            logText
            HStack {
                Button(t("Kopírovať protokol","Copy log")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(m.log.joined(separator: "\n"), forType:.string)
                }
                Spacer()
                Button(t("Zavrieť","Close")) { m.logs = false }.keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(width: 680, height: 460)
    }
}
