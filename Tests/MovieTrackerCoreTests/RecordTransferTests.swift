import Foundation
import Testing
@testable import MovieTrackerCore

@Suite struct RecordTransferTests {
    private let sample: [MovieRecord] = [
        MovieRecord(
            id: "id-1",
            title: "沙丘2",
            date: "2024.03.08",
            format: "IMAX 2D",
            cinema: "中国电影资料馆（艺术影院）",
            hall: "1号厅",
            seat: "6排8座",
            price: 68.5,
            currency: "CNY",
            note: "含明信片, 映后交流",
            special: "IMAX GT",
            region: "北京",
            year: 2024,
            updatedAt: 100
        ),
        MovieRecord(
            id: "id-2",
            title: "花样年华",
            date: "2025.02.?",
            format: "2D",
            cinema: "百老汇电影中心",
            hall: "2厅",
            seat: "5排7座",
            price: nil,
            currency: "HKD",
            note: "第一行\n第二行 \"引语\"",
            special: nil,
            region: "香港",
            year: 2025,
            updatedAt: 200
        ),
    ]

    @Test func jsonExportAndImportRoundTrip() throws {
        let data = try RecordTransfer.exportJSON(sample)
        let parsed = try RecordTransfer.parseJSON(data)
        #expect(parsed.dropped == 0)
        #expect(parsed.records == sample)
    }

    @Test func csvExportIncludesBOMHeaderAndEscapingAndRoundTrips() throws {
        let data = RecordTransfer.exportCSV(sample)
        #expect(data.starts(with: [0xEF, 0xBB, 0xBF]))
        let text = try #require(String(data: data.dropFirst(3), encoding: .utf8))
        #expect(text.hasPrefix("影片,日期,地区,格式,影院,影厅,座位,票价,币种,备注,特效厅标注\n"))

        let parsed = try RecordTransfer.parse(data: data, fileExtension: "csv")
        #expect(parsed.dropped == 0)
        #expect(parsed.records.count == 2)

        #expect(parsed.records[0].title == "沙丘2")
        #expect(parsed.records[0].price == 68.5)
        #expect(parsed.records[0].note == "含明信片, 映后交流")
        #expect(parsed.records[0].special == "IMAX GT")
        #expect(parsed.records[0].region == "北京")

        #expect(parsed.records[1].title == "花样年华")
        #expect(parsed.records[1].date == "2025.02.?")
        #expect(parsed.records[1].price == nil)
        #expect(parsed.records[1].currency == "HKD")
        #expect(parsed.records[1].note == "第一行\n第二行 \"引语\"")
    }

    @Test func tolerantJSONImportHandlesLegacyAndSnapshotFormats() throws {
        let legacyJSON = """
        [
          { "id": 12, "title": "重庆森林", "date": "2024.7.4", "price": "55", "cinema": "英皇戏院" },
          { "id": "", "title": "   ", "date": "2024.07.05" },
          { "id": "dup-id", "title": "阿飞正传", "date": "2024.08.01" },
          { "id": "dup-id", "title": "东邪西毒", "date": "2024.08.02" }
        ]
        """
        let parsed = try RecordTransfer.parse(data: Data(legacyJSON.utf8), fileExtension: nil)
        #expect(parsed.dropped == 1)
        #expect(parsed.records.count == 3)
        #expect(parsed.records[0].id == "12")
        #expect(parsed.records[0].date == "2024.07.04")
        #expect(parsed.records[0].price == 55)
        #expect(parsed.records[0].currency == "CNY")
        #expect(parsed.records[0].year == 2024)
        #expect(parsed.records[1].id == "dup-id")
        #expect(parsed.records[2].id != "dup-id")

        let snapshotJSON = """
        { "schema": 3, "records": [{ "title": "好东西", "date": "2024.11.22" }] }
        """
        let snapParsed = try RecordTransfer.parseJSON(Data(snapshotJSON.utf8))
        #expect(snapParsed.records.count == 1)
        #expect(snapParsed.records[0].title == "好东西")

        let futureJSON = """
        { "schema": 99, "records": [] }
        """
        #expect(throws: RecordTransferError.schemaTooNew(99)) {
            _ = try RecordTransfer.parseJSON(Data(futureJSON.utf8))
        }
    }

    @Test func mergeIntoDeduplicatesMatchingAndEmptySeatsAndLearnsRegions() {
        let existing = [
            MovieRecord(id: "e1", title: "沙丘2", date: "2024.03.08", cinema: "万达影城（CBD店）", seat: "5排6座", region: "北京"),
            MovieRecord(id: "e2", title: "奥本海默", date: "2023.08.30", cinema: "CGV影城", seat: "", region: "上海"),
        ]
        let incoming = [
            // 同片同日同影院同座：跳过
            MovieRecord(id: "i1", title: "沙丘2", date: "2024.3.8", cinema: "万达影城（CBD店）", seat: "5排6座"),
            // 同片同日同影院不同座（同一天二刷不同座位）：保留
            MovieRecord(id: "i2", title: "沙丘2", date: "2024.03.08", cinema: "万达影城（CBD店）", seat: "6排10座"),
            // 原记录座位为空时，新记录即使有座位也不敢放行：跳过
            MovieRecord(id: "i3", title: "奥本海默", date: "2023.08.30", cinema: "CGV影城", seat: "3排1座"),
            // 全新记录：保留并从已有记录学习地区
            MovieRecord(id: "e1", title: "头脑特工队2", date: "2024.06.21", cinema: "万达影城（CBD店）", seat: "7排8座"),
        ]

        let result = RecordTransfer.mergeInto(existing: existing, incoming: incoming, now: 999)
        #expect(result.added == 2)
        #expect(result.skipped == 2)
        #expect(result.records.count == 4)

        let addedSameDay = result.records[2]
        #expect(addedSameDay.id == "i2")
        #expect(addedSameDay.region == "北京")
        #expect(addedSameDay.updatedAt == 999)

        let addedCollidingID = result.records[3]
        #expect(addedCollidingID.id != "e1")
        #expect(addedCollidingID.region == "北京")
    }

    @Test func replacePayloadAddsTombstonesAndPreservesPostersAndAPIKeys() {
        let keys = SyncedAPIKeys(tmdb: SyncedAPIKey(value: "tk", updatedAt: 77))
        let prev = SyncPayload(
            schema: 3,
            records: [
                MovieRecord(id: "old-1", title: "旧片1", date: "2024.01.01"),
                MovieRecord(id: "keep-1", title: "保留", date: "2024.02.01"),
            ],
            tombstones: [Tombstone(id: "dead-1", deletedAt: 10)],
            posters: ["保留|2024": PosterEntry(match: nil, updatedAt: 5)],
            apiKeys: keys
        )
        let incoming = [
            MovieRecord(id: "keep-1", title: "保留", date: "2024.02.01", cinema: "百老汇"),
            MovieRecord(id: "new-1", title: "新片", date: "2025.03.03", cinema: "百老汇", region: "香港"),
        ]

        let replaced = RecordTransfer.replacePayload(prev, with: incoming, now: 500)
        #expect(replaced.records.count == 2)
        #expect(replaced.records[0].region == "香港")
        #expect(replaced.records[0].updatedAt == 500)
        #expect(replaced.posters.count == 1)
        #expect(replaced.apiKeys == keys)
        #expect(replaced.schema == 5)
        #expect(replaced.tombstones.contains { $0.id == "old-1" && $0.deletedAt == 500 })
        #expect(replaced.tombstones.contains { $0.id == "dead-1" && $0.deletedAt == 10 })
        #expect(!replaced.tombstones.contains { $0.id == "keep-1" })
    }

    @Test func fullBackupRoundTripsPostersAndNonSecretSettings() throws {
        let posters: PosterEntries = [
            "沙丘2|2024": PosterEntry(
                match: PosterMatch(id: 693134, poster: "/dune2.jpg", title: "沙丘2", year: 2024),
                updatedAt: 1234
            ),
        ]
        var aliases = TicketAliases()
        aliases.cinemas["万达cbd"] = "万达影城（CBD店）"
        let settings = AppBackupSettings(
            appearance: "dark",
            homeLayout: "tickets",
            visionMode: "local",
            visionProvider: "openai",
            visionCustomBaseURL: "https://example.com/v1",
            visionModels: ["openai": "gpt-4.1-mini"],
            ignoredCinemaMerges: ["a|b"],
            ignoredTitleFixes: ["c|d"],
            ignoredMatchReviews: ["e|f"],
            ticketAliases: aliases,
            tmdbKey: "tmdb-backup-key",
            omdbKey: "omdb-backup-key"
        )
        let payload = SyncPayload(
            schema: 3,
            records: sample,
            tombstones: [Tombstone(id: "gone", deletedAt: 35)],
            posters: posters,
            apiKeys: SyncedAPIKeys(tmdb: SyncedAPIKey(value: "should-not-export-top-level", updatedAt: 99))
        )
        let data = try RecordTransfer.exportFullBackup(
            payload: payload,
            settings: settings,
            exportedAt: "2026-12-19T01:00:00Z"
        )
        let rawObj = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(rawObj["schema"] as? Int == 3)
        #expect(rawObj["apiKeys"] == nil)
        let parsed = try RecordTransfer.parse(data: data, fileExtension: "json")
        #expect(parsed.isFullBackup)
        #expect(parsed.dropped == 0)
        #expect(parsed.records == sample)
        #expect(parsed.posters == posters)
        #expect(parsed.settings == settings)
        #expect(parsed.settings?.tmdbKey == "tmdb-backup-key")
        #expect(parsed.settings?.omdbKey == "omdb-backup-key")
        #expect(parsed.tombstones == payload.tombstones)
        var current = SyncPayload(records: sample, tombstones: [Tombstone(id: "gone", deletedAt: 10)])
        RecordTransfer.restoreTombstones(parsed.tombstones + [Tombstone(id: sample[0].id, deletedAt: 50)], into: &current)
        #expect(current.tombstones == payload.tombstones)
    }
}
