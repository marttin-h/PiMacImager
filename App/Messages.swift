import Foundation

// Preserve system diagnostics, device names, offsets and error codes in both languages.
enum Messages {
    static func localized(_ text:String, english:Bool = UserDefaults.standard.bool(forKey:"english")) -> String {
        guard english else { return text }
        if let translated = englishText[text] { return translated }
        for separator in [" – errno ", " • ", " (DA ", " (", " "] {
            if let range = text.range(of:separator,options:.backwards),
               let translated = englishText[String(text[..<range.lowerBound])] {
                return translated + text[range.lowerBound...]
            }
        }
        if text.hasPrefix("Odpojenie zlyhalo") {
            return text.replacingOccurrences(of:"Odpojenie zlyhalo",with:"Unmount failed")
                .replacingOccurrences(of:"Skontroluj otvorené súbory na karte.",with:"Close any files open on the card.")
        }
        return text.replacingOccurrences(of:"Prístup nebol udelený.",with:"Access denied.")
    }
    private static let englishText = [
        "Karta bola bezpečne vysunutá.":"Card safely ejected.",
        "Prenos skončil. Kartu vysuň ručne cez Finder.":"Transfer complete. Eject the card manually in Finder.",
        "FAT32 je pripravený. Pripoj zväzok v Diskovej utilite.":"FAT32 ready. Mount in Disk Utility.",
        "Test skončil bez zápisu. Na pripojenie vlož kartu znova.":"No data written. Reinsert the card to mount it.",
        "Obsah karty môže byť neúplný. Pred použitím ho skontroluj.":"The card may be incomplete. Check it before use.",

        "Našla sa nedokončená záloha.":"An incomplete backup already exists.",
        "Časový limit operácie vypršal.":"The operation timed out.",
        "Chýba cieľ zálohy.":"Select a backup destination.",
        "Chýba potvrdenie alebo je karta chránená proti zápisu.":"Confirmation is missing or the card is write-protected.",
        "Chýba potvrdenie.":"Confirmation required.",
        "Chýba priečinok.":"Select a folder.",
        "Chýba tabuľka MBR/GPT.":"No valid MBR or GPT partition table was found.",
        "Cieľový priečinok sa zmenil.":"The destination folder changed.",
        "Cieľový súbor sa zmenil.":"The destination file changed. Select it again.",
        "Disk Arbitration nie je dostupný.":"Disk Arbitration is unavailable.",
        "Dočasný súbor sa zmenil.":"The temporary file changed or is in use.",
        "GPT • hlavička":"Invalid GPT header.",
        "GPT • tabuľka":"Unsupported or invalid GPT entry table.",
        "IOKit nedokáže načítať médiá.":"IOKit could not list media.",
        "Iba na čítanie":"Read only",
        "Karta obsahuje systém alebo vybraný súbor.":"The card contains the system or the selected file.",
        "Karta sa zmenila alebo odpojila. Vyber ju znova.":"Card changed or disconnected. Select it again.",
        "Médium je chránené proti zápisu.":"Media is write-protected.",
        "Nedostatok miesta na celú kartu a 64 MiB rezervu.":"Allow free space for the entire card plus 64 MiB.",
        "Nemožno overiť fyzický disk":"Unable to verify physical disk",
        "Neplatná hlavička gzip.":"Invalid gzip header.",
        "Neplatný disk":"Invalid disk",
        "Neplatný súbor alebo priečinok.":"Invalid file or folder.",
        "Nesúhlasí zariadenie alebo režim.":"Device or access mode mismatch.",
        "Neznáme zariadenie":"Unknown device",
        "Neznámy disk":"Unknown disk",
        "Neznámy fyzický disk":"Unknown physical disk",
        "Neznámy oddiel":"Unknown partition",
        "Neúplné dáta na pozícii":"Incomplete data at offset",
        "Neúplné čítanie":"Incomplete read",
        "Neúplný obraz alebo neplatné hranice oddielov.":"Incomplete image or invalid partition bounds.",
        "Neúplný sektor obrazu.":"Incomplete image sector.",
        "Neúplný sektor pri zápise.":"Incomplete sector written.",
        "Nie je možné overiť bezpečný prístup ku karte.":"Unable to verify safe access to this card.",
        "Obraz je väčší ako cieľová karta.":"The image is larger than the destination card.",
        "Obraz nezodpovedá veľkosti karty.":"The image does not fit the card or its sector size.",
        "Obraz sa od kontroly zmenil. Vyber ho znova.":"The image changed after validation. Select it again.",
        "Obraz sa počas obnovy zmenil.":"The image changed during restore.",
        "Oddiely sa prekrývajú.":"Partitions overlap.",
        "SHA-256 • nezhoda dát":"SHA-256 mismatch.",
        "SHA-256 • obraz sa zmenil.":"SHA-256 mismatch. The image changed.",
        "Skontroluj obraz.":"Check the image.",
        "Vyber lokálny disk.":"Select a local disk.",
        "Vyber lokálny priečinok.":"Select a local folder.",
        "Vyber súbor .img alebo .img.gz.":"Choose an .img or .img.gz file.",
        "Výsledok formátovania MBR/FAT32 nemožno potvrdiť.":"Could not verify the MBR/FAT32 format.",
        "Záloha sa počas overenia zmenila.":"The backup changed during verification.",
        "gzip • neúplný súbor":"gzip • incomplete file",
        "gzip • zápis zlyhal":"gzip • write failed",
        "Dokončenie IMG":"Finalizing IMG",
        "IMG • čítanie":"Reading IMG",
        "Kontrola veľkosti a sektorov":"Geometry check",
        "Priečinok zálohy":"Backup folder",
        "Synchronizácia IMG":"Syncing IMG",
        "Synchronizácia karty":"Syncing card",
        "Vytvorenie IMG":"Creating IMG",
        "Zápis":"Write",
        "Čítanie karty":"Reading card",
        "Čítanie":"Read",
        "Prístup nebol udelený.":"Access denied."
    ]
}
