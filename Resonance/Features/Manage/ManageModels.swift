import Foundation

// Shapes for the owner tools (docs/api.md §7, §9, §10, §11).

nonisolated struct MatchingSummary: Codable, Hashable, Sendable {
    var pending: Int
    var review: Int
    var unmatched: Int
    var matched: Int
    var manual: Int
    var ignored: Int
    var ratePerHour: Int
    var etaSeconds: Int?
    var artistConflicts: Int
}

nonisolated struct MatchCandidate: Codable, Hashable, Sendable {
    var videoId: String
    var title: String
    var artists: [String]
    var album: String?
    var artworkUrl: String?
    var durationMs: Int?
    var score: Double
    var reasons: [String]
    var variant: String?
}

nonisolated struct MatchItem: Codable, Hashable, Sendable, Identifiable {
    var uri: String
    var title: String
    var artist: String
    var album: String?
    var durationMs: Int?
    var plays: Int
    var status: String
    var score: Double?
    var track: Track?
    var candidates: [MatchCandidate]
    var id: String { uri }
}

nonisolated struct MatchPage: Codable, Hashable, Sendable {
    var items: [MatchItem]
    var nextCursor: String?
    var total: Int
}

nonisolated struct AutoChange: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var kind: String
    var category: String
    var summary: String
    var createdAt: String
    var canUndo: Bool
    var undoneAt: String?
    var track: Track?
}

nonisolated struct AutoChangePage: Codable, Hashable, Sendable {
    var items: [AutoChange]
    var counts: [String: Int]
    var nextCursor: String?
}

nonisolated struct DuplicatePair: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var kind: String
    var a: Track
    var b: Track
    var aPlays: Int
    var bPlays: Int
    var suggestedKeep: String
}

nonisolated struct DuplicatePage: Codable, Hashable, Sendable {
    var items: [DuplicatePair]
    var nextCursor: String?
    var total: Int
}

nonisolated struct SpotifyAccount: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var label: String
    var displayName: String?
    var connected: Bool
    var bridgeEnabled: Bool
    var bridgeLastError: String?
    var bridgeLastOkAt: String?
    var syncEnabled: Bool
    var syncLastError: String?
    var syncLastOkAt: String?
    var plays: Int
    var lastPlayAt: String?
}

nonisolated struct SpotifyAccounts: Codable, Hashable, Sendable { var accounts: [SpotifyAccount] }

nonisolated struct ImportPlays: Codable, Hashable, Sendable {
    var total: Int
    var new: Int
    var alreadyImported: Int
    var msPlayed: Int
    var uniqueTracks: Int
    var newTracks: Int
}

nonisolated struct ImportLibrary: Codable, Hashable, Sendable { var tracks: Int; var albums: Int; var artists: Int; var new: Int }
nonisolated struct ImportPlaylists: Codable, Hashable, Sendable { var total: Int; var new: Int; var items: Int }

nonisolated struct ImportPreview: Codable, Hashable, Sendable {
    var plays: ImportPlays?
    var library: ImportLibrary?
    var playlists: ImportPlaylists?
    var ignoredFiles: [String]?
    var invalid: Int?
}

nonisolated struct ImportProgress: Codable, Hashable, Sendable { var done: Int; var total: Int }
nonisolated struct ImportAccountRef: Codable, Hashable, Sendable { var id: String; var label: String }

nonisolated struct ImportBatch: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var source: String
    var status: String
    var account: ImportAccountRef
    var fileNames: [String]
    var createdAt: String
    var committedAt: String?
    var rolledBackAt: String?
    var error: String?
    var preview: ImportPreview
    var progress: ImportProgress?
}

nonisolated struct ImportBatches: Codable, Hashable, Sendable { var batches: [ImportBatch] }

nonisolated struct Upload: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var fileName: String
    var status: String
    var attached: Bool
    var sizeBytes: Int
    var createdAt: String
    var errorMessage: String?
    var track: Track?
}

nonisolated struct UploadPage: Codable, Hashable, Sendable { var items: [Upload]; var next: String? }
nonisolated struct Uploads: Codable, Hashable, Sendable { var uploads: [Upload] }

nonisolated struct JobCounts: Codable, Hashable, Sendable { var queued: Int; var running: Int; var failed: Int }

nonisolated struct CacheStatus: Codable, Hashable, Sendable {
    var usedBytes: Int
    var capBytes: Int
    var fileCount: Int
    var freeDiskBytes: Int
    var pinnedBytes: Int
    var jobs: JobCounts
    var warnings: [String]
}

nonisolated struct WorkerStatus: Codable, Hashable, Sendable { var ok: Bool }

nonisolated struct SystemStatus: Codable, Hashable, Sendable {
    var version: String
    var worker: WorkerStatus
    var cache: CacheStatus
    var warnings: [String]
}

nonisolated struct JobKind: Codable, Hashable, Sendable {
    var kind: String
    var queued: Int
    var running: Int
    var failed: Int
    var done24H: Int?
}

nonisolated struct JobFailure: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var kind: String
    var attempts: Int
    var error: String?
    var payloadSummary: String
    var updatedAt: String
}

nonisolated struct Jobs: Codable, Hashable, Sendable { var kinds: [JobKind]; var failures: [JobFailure] }

nonisolated struct LogLine: Codable, Hashable, Sendable { var at: String; var level: String; var message: String; var target: String }
nonisolated struct ErrorLog: Codable, Hashable, Sendable { var items: [LogLine] }

nonisolated struct Backups: Codable, Hashable, Sendable { var status: String; var lastSuccessAt: String?; var lastError: String? }
