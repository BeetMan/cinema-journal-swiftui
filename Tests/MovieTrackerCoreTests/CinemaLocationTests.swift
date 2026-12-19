import Foundation
import Testing
@testable import MovieTrackerCore

private let cinema = "万达影城（华南MALL店）"
private let place = CinemaLocation(name: "万达影城(华南MALL店)", address: "东莞市万江街道", latitude: 23, longitude: 113)
private let key = CinemaCorrection.key(city: "东莞", cinema: cinema)

@Test func onlyUniqueLocalBranchMatches() {
    #expect(CinemaLocation.automatic(city: "东莞", cinema: cinema, candidates: [place]) == place)
    let similar = CinemaLocation(name: "万达影城（东莞华南MALL店）", address: place.address, latitude: 23, longitude: 113)
    #expect(CinemaLocation.automatic(city: "东莞", cinema: cinema, candidates: [similar, place]) == place)
    #expect(CinemaLocation.automatic(city: "广州", cinema: cinema, candidates: [place]) == nil)
    #expect(CinemaLocation.automatic(city: "东莞", cinema: cinema, candidates: [place, place]) == nil)
    #expect(CinemaLocation.automatic(city: "东莞", cinema: "万达影城（长安店）", candidates: [place]) == nil)
}

@Test func locationSyncAndBackup() throws {
    let legacy = try parseSyncPayload(Data(#"{"schema":3,"records":[]}"#.utf8))
    #expect(mergeSyncPayloads(legacy, .empty).schema == 3)
    var saved = legacy
    saved.cinemaCorrections[key] = CinemaCorrection(location: place, updatedAt: 10)
    #expect(saved.schema == 4)
    #expect(syncPayloadKey(saved) != syncPayloadKey(legacy))
    let copy = try parseSyncPayload(JSONEncoder().encode(saved))
    #expect(copy.cinemaCorrections[key]?.location == place)
    let backup = try RecordTransfer.exportFullBackup(payload: saved, settings: nil)
    #expect(try RecordTransfer.parseJSON(backup).cinemaCorrections == saved.cinemaCorrections)
    let reset = try parseSyncPayload(Data(#"{"schema":4,"records":[],"cinemaCorrections":{"东莞\n万达影城（华南MALL店）":{"updatedAt":20}}}"#.utf8))
    for result in [mergeSyncPayloads(saved, reset), mergeSyncPayloads(reset, saved)] {
        #expect(result.cinemaCorrections[key]?.updatedAt == 20)
        #expect(result.cinemaCorrections[key]?.location == nil)
        #expect(result.schema == 4)
        #expect(syncPayloadKey(result) != syncPayloadKey(saved))
    }
}
