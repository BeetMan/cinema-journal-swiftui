import Foundation

/// 随完整备份导入/导出的本机设置（含可选的 TMDB / OMDb Key；不含云端 AI 视觉识别 Key 与 WebDAV 密码/口令）
public struct AppBackupSettings: Codable, Equatable, Sendable {
    public var appearance: String?
    public var homeLayout: String?
    public var visionMode: String?
    public var visionProvider: String?
    public var visionCustomBaseURL: String?
    public var visionModels: [String: String]?
    public var ignoredCinemaMerges: [String]?
    public var ignoredTitleFixes: [String]?
    public var ignoredMatchReviews: [String]?
    public var ticketAliases: TicketAliases?
    public var tmdbKey: String?
    public var omdbKey: String?

    public init(
        appearance: String? = nil,
        homeLayout: String? = nil,
        visionMode: String? = nil,
        visionProvider: String? = nil,
        visionCustomBaseURL: String? = nil,
        visionModels: [String: String]? = nil,
        ignoredCinemaMerges: [String]? = nil,
        ignoredTitleFixes: [String]? = nil,
        ignoredMatchReviews: [String]? = nil,
        ticketAliases: TicketAliases? = nil,
        tmdbKey: String? = nil,
        omdbKey: String? = nil
    ) {
        self.appearance = appearance
        self.homeLayout = homeLayout
        self.visionMode = visionMode
        self.visionProvider = visionProvider
        self.visionCustomBaseURL = visionCustomBaseURL
        self.visionModels = visionModels
        self.ignoredCinemaMerges = ignoredCinemaMerges
        self.ignoredTitleFixes = ignoredTitleFixes
        self.ignoredMatchReviews = ignoredMatchReviews
        self.ticketAliases = ticketAliases
        self.tmdbKey = tmdbKey
        self.omdbKey = omdbKey
    }
}

/// 完整备份文件：包含观影记录、墓碑、海报匹配缓存与本机设置（可选含 TMDB / OMDb Key；不含云端 AI Key 与同步密码）
public struct FullBackup: Codable, Equatable, Sendable {
    public static let formatType = "yingjian-backup"

    public var type: String
    public var version: Int
    public var exportedAt: String
    public var schema: Int
    public var records: [MovieRecord]
    public var tombstones: [Tombstone]
    public var cinemaCorrections: CinemaCorrections?
    public var posters: PosterEntries
    public var settings: AppBackupSettings?

    enum CodingKeys: String, CodingKey {
        case type = "_type"
        case version
        case exportedAt
        case schema
        case records
        case tombstones
        case cinemaCorrections
        case posters
        case settings
    }

    public init(
        payload: SyncPayload,
        settings: AppBackupSettings? = nil,
        exportedAt: String = ISO8601DateFormatter().string(from: Date())
    ) {
        self.type = Self.formatType
        self.version = 1
        self.exportedAt = exportedAt
        self.schema = payload.cinemaCorrections.isEmpty ? 3 : 4
        self.cinemaCorrections = payload.cinemaCorrections
        self.records = payload.records
        self.tombstones = payload.tombstones
        self.posters = payload.posters
        self.settings = settings
    }
}

public struct ParsedImport: Equatable, Sendable {
    public let records: [MovieRecord]
    public let tombstones: [Tombstone]
    public let dropped: Int
    public let cinemaCorrections: CinemaCorrections
    public let posters: PosterEntries
    public let settings: AppBackupSettings?
    public let isFullBackup: Bool

    public init(
        records: [MovieRecord],
        dropped: Int,
        tombstones: [Tombstone] = [],
        posters: PosterEntries = [:],
        cinemaCorrections: CinemaCorrections = [:],
        settings: AppBackupSettings? = nil,
        isFullBackup: Bool = false
    ) {
        self.records = records
        self.dropped = dropped
        self.tombstones = tombstones
        self.cinemaCorrections = cinemaCorrections
        self.posters = posters
        self.settings = settings
        self.isFullBackup = isFullBackup
    }
}

public struct MergeImportResult: Equatable, Sendable {
    public let records: [MovieRecord]
    public let added: Int
    public let skipped: Int

    public init(records: [MovieRecord], added: Int, skipped: Int) {
        self.records = records
        self.added = added
        self.skipped = skipped
    }
}

public enum RecordTransferError: Error, LocalizedError, Equatable {
    case invalidFormat
    case schemaTooNew(Int)

    public var errorDescription: String? {
        switch self {
        case .invalidFormat:
            return "文件格式不正确，请选择影见或网页版导出的 JSON / CSV 文件"
        case .schemaTooNew(let schema):
            return "文件版本较新（schema \(schema)），请先升级影见后再导入"
        }
    }
}

/// 本地 JSON / CSV 备份导出与导入清洗、去重合并工具，格式与网页版 movie-tracker 完全兼容。
public enum RecordTransfer {
    private static let csvHeader = "影片,日期,地区,格式,影院,影厅,座位,票价,币种,备注,特效厅标注"
    private static let supportedCurrencySet = Set(supportedCurrencies)

    // MARK: - 导出

    public static func exportJSON(_ records: [MovieRecord]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(records)
    }

    public static func exportFullBackup(
        payload: SyncPayload,
        settings: AppBackupSettings?,
        exportedAt: String = ISO8601DateFormatter().string(from: Date())
    ) throws -> Data {
        let backup = FullBackup(payload: payload, settings: settings, exportedAt: exportedAt)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(backup)
    }

    public static func exportCSV(_ records: [MovieRecord]) -> Data {
        var lines = [csvHeader]
        lines.reserveCapacity(records.count + 1)
        for r in records {
            let priceText: String
            if let price = r.price, price.isFinite {
                priceText = price.truncatingRemainder(dividingBy: 1) == 0
                    ? String(format: "%.0f", price)
                    : String(price)
            } else {
                priceText = ""
            }
            let cur = r.currency.trimmingCharacters(in: .whitespacesAndNewlines)
            let row = [
                r.title,
                r.date,
                r.region,
                r.format,
                r.cinema,
                r.hall,
                r.seat,
                priceText,
                cur.isEmpty ? "CNY" : cur,
                r.note ?? "",
                r.special ?? "",
            ]
            lines.append(row.map(escapeCSV).joined(separator: ","))
        }
        let body = "\u{FEFF}" + lines.joined(separator: "\n")
        return Data(body.utf8)
    }

    // MARK: - 导入解析

    public static func parse(data: Data, fileExtension: String?) throws -> ParsedImport {
        switch fileExtension?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "csv":
            return try parseCSV(data)
        case "json":
            return try parseJSON(data)
        default:
            if let first = firstNonWhitespaceASCIIByte(in: data), first == UInt8(ascii: "[") || first == UInt8(ascii: "{") {
                return try parseJSON(data)
            }
            return try parseCSV(data)
        }
    }

    public static func parseJSON(_ data: Data) throws -> ParsedImport {
        guard let raw = try? JSONSerialization.jsonObject(with: data) else {
            throw RecordTransferError.invalidFormat
        }
        let rawItems: [Any]
        var corrections: CinemaCorrections = [:]
        var posters: PosterEntries = [:]
        var settings: AppBackupSettings?
        var isFullBackup = false
        var tombstones: [Tombstone] = []

        if let array = raw as? [Any] {
            rawItems = array
        } else if let dict = raw as? [String: Any] {
            if let schema = numberValue(dict["schema"]).map(Int.init), schema > schemaVersion {
                throw RecordTransferError.schemaTooNew(schema)
            }
            if dict["_type"] as? String == FullBackup.formatType {
                guard dict["version"] as? Int == 1 else { throw RecordTransferError.invalidFormat }
                isFullBackup = true
                if let entries = dict["tombstones"] as? [Any] {
                    tombstones = try JSONDecoder().decode([Tombstone].self, from: JSONSerialization.data(withJSONObject: entries))
                }
            }
            if let entries = dict["cinemaCorrections"] as? [String: Any] {
                corrections = try JSONDecoder().decode(CinemaCorrections.self, from: JSONSerialization.data(withJSONObject: entries))
            }
            if let rawPosters = dict["posters"],
               let posterData = try? JSONSerialization.data(withJSONObject: rawPosters),
               let decodedPosters = try? JSONDecoder().decode(PosterEntries.self, from: posterData) {
                posters = decodedPosters
            }
            if let rawSettings = dict["settings"],
               let settingsData = try? JSONSerialization.data(withJSONObject: rawSettings),
               let decodedSettings = try? JSONDecoder().decode(AppBackupSettings.self, from: settingsData) {
                settings = decodedSettings
            }
            guard let items = dict["records"] as? [Any] else {
                throw RecordTransferError.invalidFormat
            }
            rawItems = items
        } else {
            throw RecordTransferError.invalidFormat
        }

        var sanitized: [MovieRecord] = []
        var usedIDs: Set<String> = []
        var dropped = 0

        for item in rawItems {
            guard var record = sanitizeJSONRecord(item) else {
                dropped += 1
                continue
            }
            if !usedIDs.insert(record.id).inserted {
                record.id = UUID().uuidString.lowercased()
                usedIDs.insert(record.id)
            }
            sanitized.append(record)
        }

        return ParsedImport(
            records: sanitized,
            dropped: dropped,
            tombstones: tombstones,
            posters: posters,
            cinemaCorrections: corrections,
            settings: settings,
            isFullBackup: isFullBackup
        )
    }

    public static func parseCSV(_ data: Data) throws -> ParsedImport {
        guard var text = String(data: data, encoding: .utf8) else {
            throw RecordTransferError.invalidFormat
        }
        if text.unicodeScalars.first == "\u{FEFF}" {
            text.unicodeScalars.removeFirst()
        }
        let rows = parseCSVRows(text)
        guard let header = rows.first, !header.isEmpty else {
            throw RecordTransferError.invalidFormat
        }

        let columns = header.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        func index(of aliases: [String]) -> Int? {
            for alias in aliases {
                if let idx = columns.firstIndex(of: alias) { return idx }
            }
            return nil
        }

        guard let titleIdx = index(of: ["影片", "片名", "title"]) else {
            throw RecordTransferError.invalidFormat
        }
        let dateIdx = index(of: ["日期", "date"])
        let regionIdx = index(of: ["地区", "城市", "region"])
        let formatIdx = index(of: ["格式", "制式", "format"])
        let cinemaIdx = index(of: ["影院", "cinema"])
        let hallIdx = index(of: ["影厅", "hall"])
        let seatIdx = index(of: ["座位", "seat"])
        let priceIdx = index(of: ["票价", "price"])
        let currencyIdx = index(of: ["币种", "currency"])
        let noteIdx = index(of: ["备注", "note"])
        let specialIdx = index(of: ["特效厅标注", "特效厅", "特效", "special"])

        func cell(_ row: [String], _ idx: Int?) -> String {
            guard let idx, idx < row.count else { return "" }
            return row[idx].trimmingCharacters(in: .whitespacesAndNewlines)
        }

        var records: [MovieRecord] = []
        var dropped = 0
        for row in rows.dropFirst() {
            if row.allSatisfy({ $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
                continue
            }
            let title = cell(row, titleIdx)
            guard !title.isEmpty else {
                dropped += 1
                continue
            }
            let date = normalizeDate(cell(row, dateIdx))
            let rawCurrency = cell(row, currencyIdx).uppercased()
            let currency = supportedCurrencySet.contains(rawCurrency) ? rawCurrency : "CNY"
            let rawNote = cell(row, noteIdx)
            let rawSpecial = cell(row, specialIdx)
            let price = numberValue(cell(row, priceIdx))

            records.append(MovieRecord(
                id: UUID().uuidString.lowercased(),
                title: title,
                date: date,
                format: cell(row, formatIdx),
                cinema: cell(row, cinemaIdx),
                hall: cell(row, hallIdx),
                seat: cell(row, seatIdx),
                price: price,
                currency: currency,
                note: rawNote.isEmpty ? nil : rawNote,
                special: rawSpecial.isEmpty ? nil : rawSpecial,
                region: cell(row, regionIdx),
                year: MovieRecord.deriveYear(from: date),
                updatedAt: 0
            ))
        }

        return ParsedImport(records: records, dropped: dropped)
    }

    // MARK: - 去重合并与替换

    public static func dedupBase(title: String, date: String, cinema: String) -> String {
        func normalizeText(_ s: String) -> String {
            s.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: #"[\s\u{3000}]+"#, with: " ", options: .regularExpression)
        }
        return [normalizeText(title), normalizeDate(date), normalizeText(cinema)].joined(separator: "|")
    }

    public static func normSeat(_ seat: String) -> String {
        seat.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
    }

    public static func mergeInto(
        existing: [MovieRecord],
        incoming: [MovieRecord],
        now: Int64
    ) -> MergeImportResult {
        var seen: [(base: String, seat: String)] = existing.map {
            (dedupBase(title: $0.title, date: $0.date, cinema: $0.cinema), normSeat($0.seat))
        }
        let regionMap = learnRegionMap(existing)
        var usedIDs = Set(existing.map(\.id))
        var merged = existing
        var added = 0
        var skipped = 0

        for var item in incoming {
            let base = dedupBase(title: item.title, date: item.date, cinema: item.cinema)
            let seat = normSeat(item.seat)
            let isDuplicate = seen.contains { entry in
                entry.base == base && (entry.seat == seat || entry.seat.isEmpty || seat.isEmpty)
            }
            if isDuplicate {
                skipped += 1
                continue
            }

            seen.append((base, seat))
            if item.region.isEmpty {
                item.region = regionMap[item.cinema] ?? ""
            }
            if usedIDs.contains(item.id) || item.id.isEmpty {
                item.id = UUID().uuidString.lowercased()
            }
            usedIDs.insert(item.id)
            item.year = MovieRecord.deriveYear(from: item.date)
            item.updatedAt = now
            merged.append(item)
            added += 1
        }

        return MergeImportResult(records: merged, added: added, skipped: skipped)
    }

    public static func replacePayload(
        _ prev: SyncPayload,
        with incoming: [MovieRecord],
        now: Int64
    ) -> SyncPayload {
        let regionMap = learnRegionMap(incoming)
        let nextRecords = incoming.map { record in
            var copy = record
            if copy.region.isEmpty {
                copy.region = regionMap[copy.cinema] ?? ""
            }
            copy.year = MovieRecord.deriveYear(from: copy.date)
            copy.updatedAt = now
            return copy
        }

        let nextIDs = Set(nextRecords.map(\.id))
        var tombstonesByID: [String: Int64] = [:]
        for t in prev.tombstones where !nextIDs.contains(t.id) {
            tombstonesByID[t.id] = max(tombstonesByID[t.id] ?? 0, t.deletedAt)
        }
        for old in prev.records where !nextIDs.contains(old.id) {
            tombstonesByID[old.id] = max(tombstonesByID[old.id] ?? 0, now)
        }
        let nextTombstones = tombstonesByID
            .sorted { $0.key < $1.key }
            .map { Tombstone(id: $0.key, deletedAt: $0.value) }

        return SyncPayload(
            schema: prev.schema,
            records: nextRecords,
            tombstones: nextTombstones,
            posters: prev.posters,
            cinemaCorrections: prev.cinemaCorrections,
            apiKeys: prev.apiKeys
        )
    }

    /// 手动导入保留本机在用的记录，其余删除标记按最新时间合并。
    public static func restoreTombstones(_ entries: [Tombstone], into payload: inout SyncPayload) {
        guard !entries.isEmpty else { return }
        let live = Set(payload.records.map(\.id))
        var deleted: [String: Int64] = [:]
        for t in payload.tombstones + entries where !live.contains(t.id) {
            deleted[t.id] = max(deleted[t.id] ?? 0, t.deletedAt)
        }
        payload.tombstones = deleted.map { Tombstone(id: $0.key, deletedAt: $0.value) }.sorted { $0.id < $1.id }
    }

    // MARK: - 内部工具

    private static func escapeCSV(_ value: String) -> String {
        if value.contains(",") || value.contains("\"") || value.contains("\n") || value.contains("\r") {
            return "\"\(value.replacingOccurrences(of: "\"", with: "\"\""))\""
        }
        return value
    }

    private static func parseCSVRows(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var inQuotes = false
        var iterator = text.makeIterator()
        var current = iterator.next()

        while let ch = current {
            if inQuotes {
                if ch == "\"" {
                    let next = iterator.next()
                    if next == "\"" {
                        field.append("\"")
                        current = iterator.next()
                    } else {
                        inQuotes = false
                        current = next
                    }
                } else {
                    field.append(ch)
                    current = iterator.next()
                }
            } else {
                switch ch {
                case "\"":
                    if field.isEmpty {
                        inQuotes = true
                    } else {
                        field.append(ch)
                    }
                    current = iterator.next()
                case ",":
                    row.append(field)
                    field = ""
                    current = iterator.next()
                case "\r":
                    let next = iterator.next()
                    row.append(field)
                    rows.append(row)
                    row = []
                    field = ""
                    current = (next == "\n") ? iterator.next() : next
                case "\n":
                    row.append(field)
                    rows.append(row)
                    row = []
                    field = ""
                    current = iterator.next()
                default:
                    field.append(ch)
                    current = iterator.next()
                }
            }
        }

        if !field.isEmpty || !row.isEmpty {
            row.append(field)
            rows.append(row)
        }
        return rows
    }

    private static func sanitizeJSONRecord(_ raw: Any) -> MovieRecord? {
        guard let dict = raw as? [String: Any] else { return nil }
        let title = stringValue(dict["title"])
        guard !title.isEmpty else { return nil }

        let rawID = stringValue(dict["id"])
        let id = (!rawID.isEmpty && rawID.count <= 64) ? rawID : UUID().uuidString.lowercased()
        let date = normalizeDate(stringValue(dict["date"]))
        let rawCurrency = stringValue(dict["currency"]).uppercased()
        let currency = supportedCurrencySet.contains(rawCurrency) ? rawCurrency : "CNY"
        let year = numberValue(dict["year"]).flatMap { $0.truncatingRemainder(dividingBy: 1) == 0 ? Int($0) : nil }
            ?? MovieRecord.deriveYear(from: date)
        let note = stringValue(dict["note"])
        let special = stringValue(dict["special"])
        let updated = numberValue(dict["updatedAt"]).flatMap { $0 >= 0 ? Int64($0) : nil } ?? 0

        return MovieRecord(
            id: id,
            title: title,
            date: date,
            format: stringValue(dict["format"]),
            cinema: stringValue(dict["cinema"]),
            hall: stringValue(dict["hall"]),
            seat: stringValue(dict["seat"]),
            price: numberValue(dict["price"]),
            currency: currency,
            note: note.isEmpty ? nil : note,
            special: special.isEmpty ? nil : special,
            region: stringValue(dict["region"]),
            year: year,
            updatedAt: updated
        )
    }

    private static func stringValue(_ raw: Any?) -> String {
        if let s = raw as? String {
            return s.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let n = raw as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() {
            let value = n.doubleValue
            if value.isFinite {
                return value.truncatingRemainder(dividingBy: 1) == 0 ? String(format: "%.0f", value) : String(value)
            }
        }
        return ""
    }

    private static func numberValue(_ raw: Any?) -> Double? {
        if let n = raw as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() {
            return n.doubleValue.isFinite ? n.doubleValue : nil
        }
        if let s = raw as? String {
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, let n = Double(trimmed), n.isFinite else { return nil }
            return n
        }
        return nil
    }

    private static func firstNonWhitespaceASCIIByte(in data: Data) -> UInt8? {
        for byte in data {
            if byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D { continue }
            return byte
        }
        return nil
    }
}
