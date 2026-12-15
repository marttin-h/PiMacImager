import Foundation
import zlib

// Only parse the first bounded chunk. Never mount or execute content from an image.
enum ImageMap {
    static func parse(_ data: UnsafeRawBufferPointer, block: Int, limit: Int64) throws -> Layout {
        guard [512,1024,2048,4096].contains(block), data.count >= 2*block,
              data[510] == 0x55, data[511] == 0xaa else { throw Failure("Chýba tabuľka MBR/GPT.") }
        func number(_ at: Int, _ count: Int = 4) -> UInt64 {
            (0..<count).reduce(UInt64(0)) { $0 | (UInt64(data[at + $1]) << ($1 * 8)) }
        }
        let sectors = UInt64(max(0, limit) / Int64(block))
        let entries = stride(from:446,to:510,by:16).filter { data[$0+4] != 0 }
        let gpt = entries.contains { data[$0+4] == 0xee }
        var parts: [Partition] = []
        func add(_ id: Int, _ name: String, _ type: String, _ start: UInt64, _ length: UInt64) throws {
            guard start > 0, start < sectors, length > 0, length <= sectors - start else {
                throw Failure("Neúplný obraz alebo neplatné hranice oddielov.")
            }
            parts.append(Partition(id:"#\(id)", name:name.isEmpty ? type : name, kind:type,
                                   bytes:Int64(length)*Int64(block), offset:Int64(start)*Int64(block)))
        }
        if gpt {
            let b = block
            guard data[b..<(b+8)].elementsEqual("EFI PART".utf8),
                  number(b+12) >= 92, number(b+12) <= b, number(b+24,8) == 1,
                  number(b+32,8) < sectors else { throw Failure("GPT • hlavička") }
            let first = number(b+40,8), last = number(b+48,8)
            let lba = number(b+72,8), count = number(b+80), width = number(b+84)
            guard lba >= 2, lba < UInt64(data.count / block), first <= last, last < number(b+32,8),
                  count > 0, count <= 16384, width >= 128, width <= 4096, width % 8 == 0,
                  count*width <= UInt64(data.count) - lba*UInt64(block),
                  lba + (count*width + UInt64(block-1))/UInt64(block) <= first else { throw Failure("GPT • tabuľka") }
            let start = Int(lba)*block
            var header = Array(data[b..<(b+Int(number(b+12)))])
            header.replaceSubrange(16..<20, with: [0,0,0,0])
            let headerCRC = header.withUnsafeBufferPointer { crc32(0,$0.baseAddress,UInt32($0.count)) }
            guard headerCRC == number(b+16),
                  crc32(0,data.baseAddress!.advanced(by:start).assumingMemoryBound(to:UInt8.self),UInt32(count*width)) == number(b+88)
            else { throw Failure("GPT • CRC32") }
            let types = [
                "af3dc60f838472478e793d69d8477de4":"Linux",
                "28732ac11ff8d211ba4b00a0c93ec93b":"EFI",
                "a2a0d0ebe5b9334487c068b6b72699c7":"Microsoft Basic Data",
                "ef57347c0000aa11aa1100306543ecac":"APFS",
                "005346480000aa11aa1100306543ecac":"HFS+",
                "6dfd5706aba4c44384e50933c84b4f4f":"Linux swap"
            ]
            for index in 0..<Int(count) {
                let entry = start + index*Int(width)
                let guid = data[entry..<(entry+16)]
                if guid.allSatisfy({ $0 == 0 }) { continue }
                let key = guid.map { String(format:"%02x",$0) }.joined()
                let lo = number(entry+32,8), hi = number(entry+40,8)
                guard lo >= first, hi >= lo, hi <= last else { throw Failure("GPT • LBA") }
                let units = stride(from:entry+56,to:entry+128,by:2).map { UInt16(number($0,2)) }.prefix { $0 != 0 }
                let title = String(decoding:units,as:UTF16.self).components(separatedBy:.controlCharacters).joined()
                try add(index+1,title,types[key] ?? "GPT \(key.prefix(8))",lo,hi-lo+1)
            }
        } else {
            let types: [UInt8:String] = [1:"FAT12",4:"FAT16",6:"FAT16",7:"NTFS / exFAT",11:"FAT32",12:"FAT32",
                14:"FAT16",5:"Extended",15:"Extended",0x82:"Linux swap",0x83:"Linux",0x8e:"Linux LVM",0xaf:"HFS+",0xef:"EFI"]
            for entry in entries {
                let kind = data[entry+4]
                let type = types[kind] ?? String(format:"MBR 0x%02X",kind)
                try add((entry-446)/16+1,"",type,number(entry+8),number(entry+12))
            }
        }
        parts.sort { $0.offset < $1.offset }
        var end: Int64 = 0
        for part in parts {
            guard part.offset >= end else { throw Failure("Oddiely sa prekrývajú.") }
            end = part.offset + part.bytes
        }
        guard !parts.isEmpty else { throw Failure("Chýba tabuľka MBR/GPT.") }
        return Layout(scheme:gpt ? "GUID_partition_scheme" : "FDisk_partition_scheme",parts:parts,smart:"—",builtIn:nil)
    }
}
