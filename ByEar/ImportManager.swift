import Foundation
struct SoundfontFile: Identifiable {
    let url: URL
    var id: String { url.path }
    var name: String { url.lastPathComponent }
    var sizeMB: Double { Double((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) / 1_000_000 }
}
final class ImportManager: ObservableObject {
    @Published var soundfonts: [SoundfontFile] = []
    var folder: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("Soundfonts", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
    func refresh() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        var found: [URL] = []
        if let e = FileManager.default.enumerator(at: docs, includingPropertiesForKeys: nil) {
            for case let url as URL in e where url.pathExtension.lowercased() == "sf2" { found.append(url) }
        }
        soundfonts = found.sorted { $0.lastPathComponent < $1.lastPathComponent }.map { SoundfontFile(url: $0) }
    }
    func importSF2(from picked: URL) -> String {
        let scoped = picked.startAccessingSecurityScopedResource()
        defer { if scoped { picked.stopAccessingSecurityScopedResource() } }
        guard picked.pathExtension.lowercased() == "sf2" else {
            return "Not imported: \(picked.lastPathComponent) is not an SF2 file. SF3 will not load in Apple's sampler."
        }
        do {
            let handle = try FileHandle(forReadingFrom: picked)
            let head = handle.readData(ofLength: 12)
            try handle.close()
            let text = String(decoding: head, as: UTF8.self)
            guard text.hasPrefix("RIFF"), text.contains("sfbk") else {
                return "Not imported: \(picked.lastPathComponent) does not look like a real SF2 soundbank."
            }
            let dest = folder.appendingPathComponent(picked.lastPathComponent)
            if FileManager.default.fileExists(atPath: dest.path) { try FileManager.default.removeItem(at: dest) }
            try FileManager.default.copyItem(at: picked, to: dest)
            refresh()
            return "Imported \(dest.lastPathComponent). \(soundfonts.count) soundfont\(soundfonts.count == 1 ? "" : "s") in Blind Life Simulatron now. Nothing was uploaded."
        } catch {
            return "Import failed loudly: \(error.localizedDescription)"
        }
    }
    func delete(_ file: SoundfontFile) -> String {
        do { try FileManager.default.removeItem(at: file.url); refresh(); return "Deleted \(file.name)." }
        catch { return "Delete failed: \(error.localizedDescription)" }
    }
}
