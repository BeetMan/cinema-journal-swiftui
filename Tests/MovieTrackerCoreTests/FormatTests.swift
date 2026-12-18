import Testing
@testable import MovieTrackerCore

@Test func formatCategoryMatchesWeb() {
    #expect(formatCategory(format: "IMAX 2D", special: "IMAX GT") == "激光 IMAX")
    #expect(formatCategory(format: "IMAX 70mm 胶片", special: "IMAX GT 胶片") == "IMAX（胶片）")
    #expect(formatCategory(format: "IMAX 2D", special: "IMAX 球幕") == "IMAX（球幕）")
    #expect(formatCategory(format: "IMAX 2D", special: nil) == "IMAX（氙灯）")
    #expect(formatCategory(format: "2D", special: "杜比影院") == "杜比视界")
    #expect(formatCategory(format: "CINITY LED 2D", special: "CINITY LED") == "CINITY")
    #expect(formatCategory(format: "中国巨幕 CGS 2D", special: nil) == "中国巨幕")
    #expect(formatCategory(format: "2D", special: "mx4d") == "MX4D")
    #expect(formatCategory(format: "球幕 2D", special: "球幕影院") == "球幕")
    #expect(formatCategory(format: "2D", special: "飞行影院") == "环幕 / 飞行")
    #expect(formatCategory(format: "2D", special: "4D 动感") == "4D 动感")
    #expect(formatCategory(format: "35mm 胶片", special: nil) == "胶片")
    #expect(formatCategory(format: "3D", special: nil) == "普通 3D")
    #expect(formatCategory(format: "", special: nil) == "其他")
}

/// 期望值由网页版 canvasKit.ticketNumber 算出，保证两边票根编号一致
@Test func ticketNumberMatchesWeb() {
    #expect(ticketNumber(for: "3f2504e0-4f89-11d3-9a0c-0305e82c3301") == 86_315_680)
    #expect(ticketNumber(for: "沙丘3") == 45_492_789)
}
