import zlib
import Foundation
import DiskArbitration

func require(_ condition: Bool, _ label: String) {
    guard condition else { fatalError(label) }
    print("OK •", label)
}

func exercise() throws {
    func accepts(_ name: String, _ bus: String, _ builtIn: Bool, _ removable: Bool = true) -> Bool {
        Card.eligible(bsd: name, bus: bus, whole: true, removable: removable, internalDisk: builtIn, bytes: 4096, block: 512)
    }
    require(!accepts("disk0", "USB", false), "disk0 zablokovaný")
    require(!accepts("disk4s1", "USB", false), "oddiel zablokovaný")
    require(!accepts("disk4", "Disk Image", false), "virtuálny disk zablokovaný")
    require(!accepts("disk1", "PCI-Express", true), "interný SSD zablokovaný")
    require(!accepts("disk7", "USB", false, false), "pevný USB disk zablokovaný")
    require(accepts("disk5", "USB", false), "vymeniteľné USB médium")
    require(accepts("disk10", "Secure Digital", true), "vstavaná čítačka SD")
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: dir) }
    let source = dir.appendingPathComponent("source")
    let image = dir.appendingPathComponent("backup.img")
    var data = Data(repeating: 0xA7, count: 4 * 1024 * 1024)
    data.append(Data(repeating: 0x51, count: 512))
    try data.write(to: source)
    func copy(_ count: Int, validate: () throws -> Void = {}) throws {
        let handle = try FileHandle(forReadingFrom: source)
        defer { try? handle.close() }
        try Transfer.copyImage(from: handle.fileDescriptor, bytes: Int64(count), block: 512, target: image, progress: { _ in }, validate: validate)
    }
    try copy(data.count)
    require(try Data(contentsOf: image) == data, "IMG je bajt po bajte zhodný vrátane posledného sektora")
    do { try copy(512); fatalError("Prepísanie") } catch { }
    require(try Data(contentsOf: image) == data, "existujúci súbor zachovaný")
    try fm.removeItem(at: image)
    do { try copy(data.count + 512); fatalError("Chýba chyba EOF") } catch { }
    require(try fm.contentsOfDirectory(atPath: dir.path) == ["source"], "upratanie po neúplnom čítaní")
    do { try copy(data.count) { throw Failure("Zmena karty") }; fatalError("Zámena") } catch {}
    require(try fm.contentsOfDirectory(atPath: dir.path) == ["source"], "zámena karty pred dokončením")
    do { try copy(data.count) { try Data([42]).write(to: image) }; fatalError("Prepis počas kopírovania") } catch {}
    require(try Data(contentsOf: image) == Data([42]), "ochrana pred prepisom počas kopírovania")
    func rejects(_ label: String, _ operation: () throws -> Void) {
        do { try operation(); fatalError(label) } catch { print("OK •", label) }
    }
    let parts: [DiskTool.Row] = [
        ["DeviceIdentifier":"disk9s1","Content":"Windows_FAT_32","VolumeName":"bootfs","Size":512],
        ["DeviceIdentifier":"disk9s2","Content":"Linux","Size":3072]
    ]
    func layout(_ p: [DiskTool.Row], scheme: String = "FDisk_partition_scheme") throws -> Layout {
        try DiskTool.parse("disk9", list:["AllDisksAndPartitions":[
            ["DeviceIdentifier":"disk9","Content":scheme,"Partitions":p]
        ]], info:["DeviceIdentifier":"disk9","Internal":true])
    }
    let map = try layout(parts)
    require(map.parts.map(\.type) == ["FAT32","Linux"] && map.parts.map(\.name) == ["bootfs","disk9s2"], "FAT32 a Linux bez názvu")
    require(map.outside(4096) == 512 && map.outside(100) == nil, "priestor mimo oddielov")
    require(!map.formatted, "dva oddiely nie sú úspešný formát")
    var single = parts[0]
    single["VolumeName"] = "SDCARD"
    require(try layout([single]).formatted, "výsledok FAT32 / MBR / SDCARD")
    require(try !layout([single],scheme:"GUID_partition_scheme").formatted, "GPT nie je MBR")
    rejects("oddiel iného disku") { _ = try layout([["DeviceIdentifier":"disk8s1"]]) }
    var simulated: [[String]] = []
    func formatMock(_ args: [String]) throws -> Data {
        simulated.append(args)
        let result: DiskTool.Row = ["AllDisksAndPartitions":[
            ["DeviceIdentifier":"disk9","Content":"FDisk_partition_scheme","Partitions":[single]]
        ]]
        return try PropertyListSerialization.data(fromPropertyList:result,format:.xml,options:0)
    }
    rejects("formátovanie blokuje disk0") { _ = try DiskTool.formatAndCheck("disk0",execute:formatMock,revalidate:{}) }
    rejects("formátovanie blokuje oddiel") { _ = try DiskTool.formatAndCheck("disk9s1",execute:formatMock,revalidate:{}) }
    rejects("výmena karty pred formátovaním") {
        _ = try DiskTool.formatAndCheck("disk9",execute:formatMock,revalidate:{ throw Failure("výmena") })
    }
    require(simulated.isEmpty,"bez príkazu pri odmietnutí")
    let result = try DiskTool.formatAndCheck("disk9",execute:formatMock,revalidate:{})
    require(result == "disk9s1" && simulated == [
        ["eraseDisk","-noEFI","FAT32","SDCARD","MBRFormat","disk9"],["list","-plist","disk9"]
    ],"simulácia formátovania a kontrola výsledku")
    let apfs: [DiskTool.Row] = [["DeviceIdentifier":"disk3","APFSPhysicalStores":[["DeviceIdentifier":"disk0s2"],["DeviceIdentifier":"disk9s3"]]]]
    require(try DiskTool.stores("disk3s1s1", rows:apfs,physical:["disk0","disk9"]) == ["disk0","disk9"],"všetky fyzické disky APFS")
    rejects("neznámy fyzický disk") { _ = try DiskTool.stores("disk3",rows:apfs,physical:["disk0"]) }
    rejects("neplatné ID zariadenia") { _ = try DiskTool.whole("disk9abc") }

    data.replaceSubrange(0..<512, with: Data(repeating:0,count:512))
    data[450] = 0x83; data[454] = 1; data[459] = 32
    data[510] = 0x55; data[511] = 0xaa
    try data.write(to:source)
    let size = Int64(data.count)
    let target = dir.appendingPathComponent("restore-test")
    for ext in ["img","img.gz"] {
        let url = dir.appendingPathComponent("valid." + ext)
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        var logged = "", verified: Int64 = 0
        try Transfer.copyImage(from: input.fileDescriptor, bytes:size, block:512, target:url, verify:true,
                               log:{ logged = $0 }, verifying:{ verified = $0 }, progress:{ _ in }, validate:{})
        let info = try Images.inspect(url, capacity:size, block:512, progress:{_ in})
        require(info.layout.parts.first?.type == "Linux","náhľad oddielu " + ext)
        require(logged.hasSuffix(info.digest) && info.digest.count == 64 && verified == size, "SHA-256 " + ext)
        rejects("malá karta " + ext) { _ = try Images.inspect(url,capacity:size-512,block:512,progress:{_ in}) }
        try Data().write(to: target)
        let output = try FileHandle(forWritingTo:target)
        defer { try? output.close() }
        func restore(_ validate: () throws -> Void = {}) throws {
            try Images.restore(info,to:output.fileDescriptor,capacity:size,block:512,progress:{_ in},validate:validate)
        }
        rejects("zámena karty pred zápisom " + ext) { try restore { throw Failure("zámena") } }
        require(try Data(contentsOf:target).isEmpty,"pri zámene sa nič nezapísalo " + ext)
        try restore()
        require(try Data(contentsOf:target) == data,"obnova vrátane posledného sektora " + ext)
        var damaged = try Data(contentsOf:url)
        damaged[damaged.count-6] ^= 0x01
        try damaged.write(to:url, options:.atomic)
        rejects("výmena obrazu po kontrole " + ext) { try restore() }
        if ext == "img.gz" {
            rejects("poškodený CRC gzip") { _ = try Images.inspect(url,capacity:size,block:512,progress:{_ in}) }
            try damaged.dropLast(10).write(to:url)
            rejects("skrátený gzip") { _ = try Images.inspect(url,capacity:size,block:512,progress:{_ in}) }
        }
    }
    func inspectData(_ value: Data) throws {
        try value.write(to:image)
        _ = try Images.inspect(image,capacity:size,block:512,progress:{_ in})
    }
    rejects("neúplný sektor") { try inspectData(data.dropLast()) }
    rejects("oddiel mimo obrazu") { try inspectData(data.prefix(4096)) }
    data[450] = 0xee
    rejects("chýbajúca GPT hlavička") { try inspectData(data) }
    data.replaceSubrange(512..<520, with:"EFI PART".utf8)
    rejects("neplatná GPT tabuľka aj pri platnom podpise") { try inspectData(data) }
    var gpt = Data(repeating:0,count:1024*1024)
    func put(_ at:Int,_ n:Int) {
        for i in 0..<4 { gpt[at+i] = UInt8(truncatingIfNeeded:n >> (8*i)) }
    }
    gpt[510] = 0x55; gpt[511] = 0xaa; gpt[450] = 0xee
    put(454,1); put(458,2047)
    gpt.replaceSubrange(512..<520,with:"EFI PART".utf8)
    put(520,65536); put(524,92); put(536,1); put(544,2047)
    put(552,34); put(560,2014); put(584,2); put(592,128); put(596,128)
    gpt.replaceSubrange(1024..<1040,with:[0xaf,0x3d,0xc6,0x0f,0x83,0x84,0x72,0x47,0x8e,0x79,0x3d,0x69,0xd8,0x47,0x7d,0xe4])
    put(1056,128); put(1064,255)
    gpt.replaceSubrange(1080..<1092,with:"rootfs".data(using:.utf16LittleEndian)!)
    func crc(_ range:Range<Int>) -> Int {
        gpt.subdata(in:range).withUnsafeBytes { Int(crc32(0,$0.bindMemory(to:UInt8.self).baseAddress,UInt32(range.count))) }
    }
    put(600,crc(1024..<17408)); put(528,crc(512..<604))
    try inspectData(gpt)
    let preview = try Images.inspect(image,capacity:Int64.max,block:0,progress:{_ in})
    require(preview.layout.parts.first?.name == "rootfs" && preview.layout.parts.first?.kind == "Linux" &&
            preview.layout.parts.first?.bytes == 65536,"GPT názov, typ a veľkosť")
    gpt[1090] ^= 1
    rejects("CRC tabuľky GPT") { try inspectData(gpt) }
    gpt[1090] ^= 1; gpt[528] ^= 1
    rejects("CRC hlavičky GPT") { try inspectData(gpt) }
    data[450] = 0x0c
    data[459] = 1; data[466] = 0x83; data[470] = 1; data[471] = 1; data[475] = 31
    try inspectData(data)
    let mbr = try Images.inspect(image,capacity:size,block:512,progress:{_ in})
    require(mbr.layout.parts.map(\.type) == ["FAT32","Linux"] && mbr.layout.parts[1].offset == 257*512,"MBR s dvoma oddielmi")
    data[471] = 0
    rejects("prekrývajúce sa oddiely MBR") { try inspectData(data) }
    data[510] = 0
    rejects("chýbajúci podpis MBR") { try inspectData(data) }
    require(BackupFiles.named(source,gzip:true).lastPathComponent == "source.img.gz","doplnenie .img.gz")
    require(BackupFiles.named(image,gzip:true).lastPathComponent == "backup.img.gz","bez zdvojenej prípony")
    require(BackupFiles.named(source,gzip:false).lastPathComponent == "source.img","doplnenie .img")
    let replacement = try BackupFiles.snapshot(image)
    func replace(_ before: FileStamp?, validate: () throws -> Void = {}) throws {
        let handle = try FileHandle(forReadingFrom:source)
        defer { try? handle.close() }
        try Transfer.copyImage(from:handle.fileDescriptor,bytes:size,block:512,target:image,replace:before,
                               verify:true,progress:{_ in},validate:validate)
    }
    let oldData = try Data(contentsOf:image)
    rejects("prerušenie pred nahradením") { try replace(replacement) { throw CancellationError() } }
    require(try Data(contentsOf:image) == oldData,"pôvodný súbor prežil prerušenie")
    try replace(replacement)
    require(try Data(contentsOf:image) == Data(contentsOf:source),"nahradenie po overení")
    let stamp = try BackupFiles.snapshot(image)
    rejects("zmena cieľa počas nahrádzania") { try replace(stamp) { try Data([99]).write(to:image,options:.atomic) } }
    require(try Data(contentsOf:image) == Data([99]),"cudzí cieľ zostal nedotknutý")
    let stale = dir.appendingPathComponent(".pimac-\(UUID().uuidString).partial")
    try Data([87]).write(to:stale)
    try Data([33]).write(to:dir.appendingPathComponent("other.partial"))
    let lock = try FileStamp.openImage(stale)
    require(flock(lock,LOCK_EX|LOCK_NB) == 0,"zámok dočasného súboru")
    require(try PartialFile.find(in:dir).isEmpty,"aktívne a cudzie súbory sa ignorujú")
    close(lock)
    let found = try PartialFile.find(in:dir)
    require(found.map(\.url.lastPathComponent) == [stale.lastPathComponent],"nájdená neúplná záloha po páde")
    try Data([4,5]).write(to:stale,options:.atomic)
    rejects("zmenený dočasný súbor zostáva zachovaný") { try found[0].trash() }
    let log = try OperationLog(.read,directory:dir)
    try log.append("a"); try log.append("b")
    require(try String(contentsOf:log.file,encoding:.utf8) == "a\nb\n","samostatný protokol")
    require(Messages.localized("Vyber lokálny disk.",english:true) == "Select a local disk.", "EN chybové hlásenie")
    require(Messages.localized("Zápis – errno 5 (I/O)",english:true) == "Write – errno 5 (I/O)", "EN diagnostika zachová kód chyby")
    if let watcher = Watcher(refresh: {}) {
        print("Disk Arbitration • \(try watcher.list().count) vhodných médií v procese testov")
    } else { print("Disk Arbitration • v procese testov nedostupný") }
}
do { try exercise() } catch { print(error.localizedDescription); exit(1) }
