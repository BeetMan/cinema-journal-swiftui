import Testing
@testable import MovieTrackerCore

@Test func filmFormatIsTheCopy() {
    #expect(filmFormat("IMAX 2D") == FilmFormat(brand: .imax, dimension: "2D"))
    #expect(filmFormat("杜比影院 3D") == FilmFormat(brand: .dolbyCinema, dimension: "3D"))
    #expect(filmFormat("杜比视界 2D") == FilmFormat(brand: .dolbyVision, dimension: "2D"))
    #expect(filmFormat("CINITY 2D") == FilmFormat(brand: .cinity, dimension: "2D"))
    #expect(filmFormat("中国巨幕 2D") == FilmFormat(brand: .cgs, dimension: "2D"))
    #expect(filmFormat("4DX") == FilmFormat(brand: .fourDX))
    #expect(filmFormat("2D") == FilmFormat(dimension: "2D"))
    #expect(filmFormat("").isEmpty)
}

@Test func soundFormatsComeWithTheCopy() {
    #expect(filmFormat("2D/杜比全景声") == FilmFormat(dimension: "2D", sound: [.dolbyAtmos]))
    #expect(filmFormat("2D/DTS:X") == FilmFormat(dimension: "2D", sound: [.dtsX]))
    #expect(filmFormat("CINITY 3D/杜比全景声") == FilmFormat(brand: .cinity, dimension: "3D", sound: [.dolbyAtmos]))
    // 杜比影院版本本来就是全景声
    #expect(filmFormat("Dolby Cinema 2D/Dolby Atmos") == FilmFormat(brand: .dolbyCinema, dimension: "2D"))
}

@Test func specialHallKeepsItsModel() {
    #expect(specialHall("IMAX GT") == SpecialHall(brand: .imax, variant: "GT"))
    #expect(specialHall("IMAX Xenon") == SpecialHall(brand: .imax, variant: "Xenon"))
    #expect(specialHall("激光IMAX厅") == SpecialHall(brand: .imax, variant: "激光"))
    #expect(specialHall("杜比影院") == SpecialHall(brand: .dolbyCinema))
    #expect(specialHall("CINITY LED") == SpecialHall(brand: .cinity, variant: "LED"))
    #expect(specialHall("ONYX LED") == SpecialHall(brand: .onyx, variant: "LED"))
    #expect(specialHall("中国巨幕") == SpecialHall(brand: .cgs))
    #expect(specialHall(nil) == nil)
    #expect(specialHall("  ") == nil)
}

@Test func normalCopyInASpecialHallStaysNormal() {
    // 在 IMAX GT 厅看普通 2D 拷贝：制式是普通 2D，特效厅是 IMAX GT
    #expect(filmFormat("2D") == FilmFormat(dimension: "2D"))
    #expect(filmFormat("2D").brand == nil)
    #expect(specialHall("IMAX GT")?.brand == .imax)
    #expect(filmFormat("2D").colorHex == formatBrandColor("普通 2D"))
}

@Test func hallColorsFollowTheStatistics() {
    #expect(specialHall("IMAX GT")?.colorHex == formatBrandColor("激光 IMAX"))
    #expect(specialHall("IMAX GT 胶片")?.colorHex == formatBrandColor("IMAX（胶片）"))
    #expect(specialHall("IMAX 球幕")?.colorHex == formatBrandColor("IMAX（球幕）"))
    #expect(specialHall("IMAX COLA")?.colorHex == formatBrandColor("激光 IMAX"))
    #expect(specialHall("IMAX Xenon")?.colorHex == formatBrandColor("IMAX（氙灯）"))
    #expect(specialHall("球幕影院")?.colorHex == formatBrandColor("球幕"))
    #expect(filmFormat("35mm 胶片").colorHex == formatBrandColor("胶片"))
    #expect(filmFormat("IMAX 70mm 胶片").colorHex == formatBrandColor("IMAX（胶片）"))
    #expect(specialHall("杜比影院")?.colorHex == formatBrandColor("杜比视界"))
}

@Test func unknownWordsAreKeptAsTheyAre() {
    #expect(specialHall("LD Plus") == SpecialHall(variant: "LD Plus"))
    #expect(specialHall("杜比影院+I27") == SpecialHall(brand: .dolbyCinema, variant: "I27"))
    #expect(filmFormat("胶片") == FilmFormat(extra: "胶片"))
    #expect(filmFormat("CINITY LED 2D") == FilmFormat(brand: .cinity, dimension: "2D", extra: "LED"))
}

@Test func everyKnownChainHasALogoName() {
    for chain in Set(cinemaChains.map(\.name)) {
        #expect(chainLogoName(chain) != nil, "\(chain) 没有 Logo 名字")
    }
    #expect(chainLogoName(cinemaChain("万达影城（CBD万达广场IMAX店）")) == "chain-wanda-rtime")
    #expect(chainLogoName(cinemaChain("万达影城（CBD万达广场IMAX店）"), on: "2024.08.01") == "chain-wanda")
    #expect(chainLogoName(cinemaChain("SFC上影影城（港汇永华IMAX店）")) == "chain-sfc")
    #expect(chainLogoName(cinemaChain("格莱美艺术影城")) == nil)
}

@Test func dolbyVisionAtmosAndCledResolveCleanly() {
    #expect(specialHall("杜比视界·全景声厅") == SpecialHall(brand: .dolbyVisionAtmos))
    #expect(specialHall("杜比视界 + 全景声") == SpecialHall(brand: .dolbyVisionAtmos))
    #expect(specialHall("杜比视界 杜比全景声厅") == SpecialHall(brand: .dolbyVisionAtmos))
    #expect(specialHall("Dolby Vision + Atmos") == SpecialHall(brand: .dolbyVisionAtmos))
    #expect(specialHall("杜比影院") == SpecialHall(brand: .dolbyCinema))
    #expect(specialHall("CLED") == SpecialHall(brand: .cled))
    #expect(filmFormat("杜比视界+全景声 2D") == FilmFormat(brand: .dolbyVisionAtmos, dimension: "2D"))
    #expect(FormatBrand.dolbyVisionAtmos.logoName == "format-dolby-vision-atmos")
    #expect(FormatBrand.cled.logoName == "format-cled")
}

@Test func dolbyFormatLogoSwitchesByRebrandDate() {
    #expect(formatLogoName(.dolbyCinema, on: "2019.11.14") == "format-dolby-cinema-legacy")
    #expect(formatLogoName(.dolbyVision, on: "2019-11-14") == "format-dolby-vision-legacy")
    #expect(formatLogoName(.dolbyAtmos, on: "2018.06.01") == "format-dolby-atmos-legacy")
    #expect(formatLogoName(.dolbyCinema, on: "2019.11.15") == "format-dolby-cinema")
    #expect(formatLogoName(.dolbyVision, on: "2020.01.01") == "format-dolby-vision")
    #expect(formatLogoName(.dolbyAtmos, on: "2019.11.15") == "format-dolby-atmos")
    #expect(formatLogoName(.dolbyCinema, on: nil) == "format-dolby-cinema")
    #expect(formatLogoName(.dolbyCinema, on: "") == "format-dolby-cinema")
    #expect(formatLogoName(.dolbyVisionAtmos, on: "2018.01.01") == "format-dolby-vision-atmos")
}
