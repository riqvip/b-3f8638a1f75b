import SwiftUI

// The Storage and Resources parts of the System page (web `routes/system`).

nonisolated struct SystemStorage: Codable, Hashable, Sendable {
    nonisolated struct Artwork: Codable, Hashable, Sendable { var bytes: Int; var files: Int; var libraryBytes: Int; var otherBytes: Int }
    nonisolated struct Files: Codable, Hashable, Sendable { var bytes: Int; var files: Int }
    nonisolated struct Cache: Codable, Hashable, Sendable { var bytes: Int; var capBytes: Int; var files: Int }
    nonisolated struct Disk: Codable, Hashable, Sendable { var freeBytes: Int; var totalBytes: Int }
    var artwork: Artwork?
    var uploads: Files?
    var cache: Cache
    var databaseBytes: Int
    var disk: Disk?
    var measuredAt: String?
    var measuring: Bool
    var measurementError: String?
}

nonisolated struct SystemResources: Codable, Hashable, Sendable {
    nonisolated struct Cpu: Codable, Hashable, Sendable { var used: Double; var resonance: Double? }
    nonisolated struct Memory: Codable, Hashable, Sendable { var usedBytes: Int; var totalBytes: Int; var resonanceBytes: Int? }
    nonisolated struct Part: Codable, Hashable, Sendable { var id: String; var cpu: Double; var memoryBytes: Int; var memoryLimitBytes: Int? }
    var cores: Int
    var cpu: Cpu
    var memory: Memory
    var swap: Memory
    var parts: [Part]
    var resonanceMeasured: Bool

    static func percent(_ share: Double) -> String {
        let p = share * 100
        return p > 0 && p < 1 ? String(format: "%.1f%%", p) : "\(Int(p.rounded()))%"
    }

    /// A container this close to its memory limit gets stopped when it goes over.
    static func nearLimit(_ part: Part) -> Bool {
        part.memoryLimitBytes.map { Double(part.memoryBytes) >= Double($0) * 0.85 } ?? false
    }
}

struct SystemStorageSection: View {
    let storage: SystemStorage

    var body: some View {
        Section {
            if let disk = storage.disk {
                VStack(alignment: .leading, spacing: 8) {
                    StorageMeter(used: disk.totalBytes - disk.freeBytes, cap: disk.totalBytes)
                    Text("\(StorageSize.text(disk.freeBytes)) free of \(StorageSize.text(disk.totalBytes)) on the server’s disk")
                }
                .padding(.vertical, 4)
            } else { Text("Measuring the server’s disk…").foregroundStyle(Theme.text2) }
            row("Songs from YouTube", "\(StorageSize.text(storage.cache.bytes)) of \(StorageSize.text(storage.cache.capBytes))", storage.cache.files, "files")
            row("Your own files", storage.uploads.map { StorageSize.text($0.bytes) }, storage.uploads?.files, "files")
            row("Artwork", storage.artwork.map { StorageSize.text($0.bytes) }, storage.artwork?.files, "images")
            LabeledContent("Database", value: StorageSize.text(storage.databaseBytes))
        } header: { Text("Storage") } footer: {
            if storage.measurementError != nil {
                Text("The last disk measurement failed\(storage.measuredAt.map { "; these figures are from \(Format.relative($0))" } ?? "").")
            } else if let at = storage.measuredAt {
                Text("Disk, your files and artwork measured \(Format.relative(at)). They’re measured at most every 10 minutes.")
            }
        }
    }

    private func row(_ title: String, _ size: String?, _ count: Int?, _ noun: String) -> some View {
        LabeledContent(title, value: size.map { "\($0) · \((count ?? 0).formatted()) \(noun)" } ?? "Measuring…")
    }
}

struct SystemResourcesSection: View {
    let resources: SystemResources
    private static let names = ["db": "Database", "server": "Server", "worker": "YouTube worker", "bgutil": "YouTube token helper", "backup": "Backups"]

    var body: some View {
        let r = resources
        Section {
            meter("CPU", "\(SystemResources.percent(r.cpu.used)) of \(r.cores) \(r.cores == 1 ? "core" : "cores")"
                + (r.cpu.resonance.map { " · Resonance \(SystemResources.percent($0))" } ?? ""),
                  used: Int(r.cpu.used * 1000), cap: 1000, mine: r.cpu.resonance.map { Int($0 * 1000) })
            memory("Memory", r.memory)
            if r.swap.totalBytes > 0 { memory("Swap", r.swap) }
            ForEach(r.parts, id: \.id) { part in
                LabeledContent(Self.names[part.id] ?? part.id) {
                    Text("\(SystemResources.percent(part.cpu)) · \(StorageSize.text(part.memoryBytes))\(part.memoryLimitBytes.map { " of \(StorageSize.text($0))" } ?? "")")
                        .foregroundStyle(SystemResources.nearLimit(part) ? .orange : Theme.text2)
                }
            }
        } header: { Text("Resources") } footer: {
            Text(r.resonanceMeasured
                ? "Your accent colour is Resonance, grey is everything else on the server. CPU is the average since the last refresh. Orange: close to its memory limit."
                : "What the whole server uses.")
        }
    }

    private func memory(_ name: String, _ m: SystemResources.Memory) -> some View {
        meter(name, "\(StorageSize.text(m.usedBytes)) of \(StorageSize.text(m.totalBytes))" + (m.resonanceBytes.map { " · Resonance \(StorageSize.text($0))" } ?? ""),
              used: m.usedBytes, cap: m.totalBytes, mine: m.resonanceBytes)
    }

    private func meter(_ name: String, _ text: String, used: Int, cap: Int, mine: Int?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(name)
                Spacer()
                Text(text).font(.system(size: 13).monospacedDigit()).foregroundStyle(Theme.text2).lineLimit(1).minimumScaleFactor(0.8)
            }
            StorageMeter(used: used, cap: cap, kept: mine)
        }
        .padding(.vertical, 4)
    }
}
