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

@Test func cityAliasesMatchLocalizedAddresses() {
    let hongKong = CinemaLocation(name: "百老汇电影中心", address: "Tuen Mun, Hong Kong", latitude: 22.40, longitude: 113.97)
    #expect(CinemaLocation.automatic(city: "香港", cinema: "百老汇电影中心", candidates: [hongKong]) == hongKong)
    #expect(CinemaLocation.automatic(city: "Hong Kong", cinema: "百老汇电影中心", candidates: [hongKong]) == hongKong)
    #expect(CinemaLocation.automatic(city: "香港特别行政区", cinema: "百老汇电影中心", candidates: [hongKong]) == hongKong)

    let macau = CinemaLocation(name: "银河影院", address: "路氹城, Macau", latitude: 22.15, longitude: 113.56)
    #expect(CinemaLocation.automatic(city: "澳门", cinema: "银河影院", candidates: [macau]) == macau)
    #expect(CinemaLocation.automatic(city: "Macao", cinema: "银河影院", candidates: [macau]) == macau)

    let taipei = CinemaLocation(name: "诚品电影院", address: "松山区, Taipei", latitude: 25.04, longitude: 121.56)
    #expect(CinemaLocation.automatic(city: "台北市", cinema: "诚品电影院", candidates: [taipei]) == taipei)
    #expect(CinemaLocation.automatic(city: "Taipei", cinema: "诚品电影院", candidates: [taipei]) == taipei)

    let tokyo = CinemaLocation(name: "新宿バルト9", address: "Shinjuku, Tokyo", latitude: 35.69, longitude: 139.70)
    #expect(CinemaLocation.automatic(city: "东京", cinema: "新宿バルト9", candidates: [tokyo]) == tokyo)
    #expect(CinemaLocation.automatic(city: "Tokyo", cinema: "新宿バルト9", candidates: [tokyo]) == tokyo)
}

@Test func cityAliasesDoNotPickOtherBranches() {
    let hongKong = CinemaLocation(name: "百老汇电影中心", address: "Tuen Mun, Hong Kong", latitude: 22.40, longitude: 113.97)
    let namesake = CinemaLocation(name: "百老汇电影中心", address: "Causeway Bay, Hong Kong", latitude: 22.28, longitude: 114.18)
    #expect(CinemaLocation.automatic(city: "香港", cinema: "百老汇电影中心",
                                     candidates: [hongKong, namesake]) == nil)

    let guangzhou = CinemaLocation(name: "百老汇电影中心", address: "Guangzhou, China", latitude: 23.13, longitude: 113.26)
    #expect(CinemaLocation.automatic(city: "香港", cinema: "百老汇电影中心",
                                     candidates: [guangzhou, hongKong]) == hongKong)
}

@Test func uniqueSameNameFallsBackWhenAddressOmitsCity() {
    let noCity = CinemaLocation(name: "百老汇电影中心", address: "Tuen Mun, New Territories", latitude: 22.40, longitude: 113.97)
    #expect(CinemaLocation.automatic(city: "香港", cinema: "百老汇电影中心", candidates: [noCity]) == noCity)

    let second = CinemaLocation(name: "百老汇电影中心", address: "Tsim Sha Tsui, Kowloon", latitude: 22.30, longitude: 114.17)
    #expect(CinemaLocation.automatic(city: "香港", cinema: "百老汇电影中心",
                                     candidates: [noCity, second]) == nil)

    // 无关的跨城 POI 不应连带拦截唯一同名命中。
    let unrelated = CinemaLocation(name: "百老汇广场", address: "深圳市罗湖区", latitude: 22.54, longitude: 114.11)
    #expect(CinemaLocation.automatic(city: "香港", cinema: "百老汇电影中心",
                                     candidates: [unrelated, noCity]) == noCity)

    // 地址明确写了另一个内地城市时，不因同名而兜底。
    #expect(CinemaLocation.automatic(city: "广州", cinema: cinema, candidates: [place]) == nil)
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
