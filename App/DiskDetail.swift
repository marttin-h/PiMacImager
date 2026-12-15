import SwiftUI

struct DiskDetail: View {
    @ObservedObject var m: Model
    let card: Card
    let compact: Bool
    var inline = false
    var showPartitionBar = true
    private func t(_ sk: String, _ en: String) -> String { m.t(sk,en) }

    static func color(_ p: Partition, _ index: Int) -> Color {
        if p.type.hasPrefix("FAT") { return Color(rgb: 0x6fafd7) }
        if p.kind.hasPrefix("Linux") { return Color(rgb: 0xdd8075) }
        return Color(rgb: [0x84ba99,0xaf99cf,0xe8b66f,0x78bcb8,0x6fafd7,0xdd8075][index % 6])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 11 : 15) {
            if !inline {
            HStack(spacing: 12) {
                Image(systemName: "sdcard").font(.system(size: 26)).foregroundStyle(Color.ocean)
                    .frame(width: 46, height: 48).background(Color.mist,in: RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 4) {
                    Text(card.name).font(.system(size: 18, weight: .bold)).lineLimit(2)
                    Text([card.bsd,card.bus,m.layout?.map].compactMap { $0 }.joined(separator:"   •   "))
                        .foregroundStyle(Color.muted).font(.callout)
                }
                Spacer()
                Text(card.size).font(.system(size: 18, weight: .bold)).foregroundStyle(Color.ocean)
                    .padding(10).panel(fill:.mist).help("\(card.bytes) B")
            }
            }
            if let layout = m.layout {
                if !compact && !inline { Divider() }
                HStack {
                    Text(t("Rozloženie oddielov","Partition layout")).fontWeight(.semibold)
                    Spacer()
                    if let outside = layout.outside(card.bytes), outside > 0 {
                        Text(t("Mimo oddielov","Outside partitions") + " • " + sizeString(outside))
                    }
                }.font(.callout).foregroundStyle(Color.muted)
                if layout.parts.isEmpty {
                    Text(t("Bez rozpoznaných oddielov.", "No recognized partitions.")).foregroundStyle(Color.muted)
                } else {
                    if layout.outside(card.bytes) != nil {
                        if showPartitionBar {
                            GeometryReader { geo in
                                HStack(spacing: 0) {
                                    ForEach(Array(layout.parts.enumerated()), id: \.element.id) { index, p in
                                        Rectangle().fill(Self.color(p,index))
                                            .frame(width: geo.size.width * CGFloat(p.bytes) / CGFloat(card.bytes))
                                            .overlay(Rectangle().strokeBorder(.black.opacity(0.13)))
                                            .help("\(p.name) • /dev/\(p.id) • \(p.type) • \(p.bytes) B")
                                    }
                                }.frame(maxWidth: .infinity, alignment:.leading).background(Color.edge)
                            }.frame(height: compact ? 22 : 32).clipShape(RoundedRectangle(cornerRadius: 6))
                        }
                    } else { Text(t("Neúplné údaje o veľkosti oddielov.", "Incomplete partition sizes.")) }
                    PartitionGrid(parts: layout.parts) { p in
                        "/dev/\(p.id) • \(p.type) • \(p.bytes) B"
                    }
                }
                if !compact {
                    let location = layout.builtIn.map { $0 ? t("Interné","Internal") : t("Externé","External") } ?? "—"
                    let smart = ["Not Supported":t("Nepodporované","Not supported"),"Verified":t("V poriadku","Verified"),"Failing":t("Zlyháva","Failing")][layout.smart] ?? layout.smart
                    VStack(spacing: 9) {
                        row(t("Umiestnenie","Location"),location,t("Kapacita","Capacity"),card.size)
                        row(t("Pripojenie","Connection"),card.bus,t("Počet oddielov","Partitions"),String(layout.parts.count))
                        row(t("Tabuľka","Scheme"),layout.map,t("Prístup","Access"),card.writable ? t("Čítanie a zápis","Read/write") : t("Iba čítanie","Read only"))
                        row("S.M.A.R.T.", smart, t("Zariadenie","Device"), "/dev/" + card.bsd)
                    }.padding(12).panel(fill: Color.adaptive(0xf8fafb,0x1b222a))
                }
            } else if !m.layoutError.isEmpty {
                Label(t("Oddiely sa nepodarilo načítať. Obnov zoznam.", "Could not read partitions. Refresh the list."),
                      systemImage: "exclamationmark.triangle").help(m.layoutError)
            } else { ProgressView().controlSize(.small) }
        }.padding(17).frame(maxWidth:.infinity,alignment:.leading).panel(border:inline ? .clear : .edge)
    }
    func row(_ k: String,_ v: String,_ k2: String,_ v2: String) -> some View {
        HStack(spacing: 22) {
            LabeledContent(k,value:v).frame(maxWidth:.infinity)
            LabeledContent(k2,value:v2).frame(maxWidth:.infinity)
        }.font(.callout)
    }
}

private struct PartitionGrid: View {
    let parts: [Partition]
    let details: (Partition) -> String

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: 20, alignment:.leading)], alignment:.leading, spacing:12) {
            ForEach(Array(parts.enumerated()), id: \.element.id) { index, p in
                HStack(alignment: .top, spacing: 8) {
                    RoundedRectangle(cornerRadius:3).fill(DiskDetail.color(p,index)).frame(width:12,height:12).padding(.top,3)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(p.name).font(.headline)
                        Text("\(p.type) • \(p.id)").font(.callout).foregroundStyle(Color.muted)
                    }
                    Spacer()
                    Text(p.bytes > 0 ? sizeString(p.bytes) : "—").monospacedDigit()
                }.help("/dev/\(p.id) • \(p.bytes) B")
            }
        }
    }
}

struct ImageDetail: View {
    @ObservedObject var m: Model
    let image: ImageInfo
    var body: some View {
        VStack(alignment:.leading,spacing:13) {
            HStack(spacing: 12) {
                Image(systemName: "externaldrive.fill").font(.system(size: 26)).foregroundStyle(Color.ocean)
                    .frame(width: 46, height: 48).background(Color.mist, in: RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 4) {
                    Text(image.url.lastPathComponent).font(.system(size: 18, weight: .bold))
                        .textSelection(.enabled).help(image.url.path)
                    let format = image.url.pathExtension.lowercased() == "gz" ? "IMG.GZ" : "IMG"
                    Text([format, image.layout.map, "\(image.bytes.formatted()) B"].joined(separator: "   •   "))
                        .foregroundStyle(Color.muted).font(.callout)
                    Text("SHA-256   " + image.digest).font(.system(.caption, design: .monospaced))
                        .foregroundStyle(Color.muted).textSelection(.enabled)
                }
                Spacer()
                Text(sizeString(image.bytes)).font(.system(size: 18, weight: .bold)).foregroundStyle(Color.ocean)
                    .fixedSize().padding(10).panel(fill: .mist)
                    .help(m.t("Veľkosť obrazu po rozbalení", "Uncompressed image size"))
            }
            GeometryReader { geo in
                ZStack(alignment:.leading) {
                    Color.edge
                    ForEach(Array(image.layout.parts.enumerated()), id:\.element.id) { index,p in
                        Rectangle().fill(DiskDetail.color(p,index))
                            .frame(width:geo.size.width*CGFloat(p.bytes)/CGFloat(image.bytes))
                            .offset(x:geo.size.width*CGFloat(p.offset)/CGFloat(image.bytes))
                            .help("\(p.name) • \(sizeString(p.bytes))")
                    }
                }
            }.frame(height:26).clipShape(RoundedRectangle(cornerRadius:6))
            PartitionGrid(parts: image.layout.parts) { p in
                "\(p.id) • \(p.type) • LBA \(p.offset / Int64(image.block)) • \(p.bytes) B"
            }
            if let rest = image.layout.outside(image.bytes), rest > 0 {
                Text(m.t("Mimo oddielov","Outside partitions") + " • " + sizeString(rest)).foregroundStyle(Color.muted)
            }
        }.padding(17).panel()
    }
}
