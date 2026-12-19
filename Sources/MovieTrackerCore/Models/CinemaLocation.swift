import Foundation

public struct CinemaLocation: Codable, Equatable, Sendable {
    public let name: String
    public let address: String
    public let latitude: Double
    public let longitude: Double

    public init(name: String, address: String, latitude: Double, longitude: Double) {
        self.name = name
        self.address = address
        self.latitude = latitude
        self.longitude = longitude
    }
}

public struct CinemaCorrection: Codable, Equatable, Sendable {
    /// 清除校正时保留时间，避免另一台设备的旧位置重新生效。
    public let location: CinemaLocation?
    public let updatedAt: Int64

    public init(location: CinemaLocation?, updatedAt: Int64) {
        self.location = location
        self.updatedAt = updatedAt
    }

    public static func key(city: String, cinema: String) -> String { city + "\n" + cinema }
}

public typealias CinemaCorrections = [String: CinemaCorrection]

public func mergeCorrections(_ a: CinemaCorrections, _ b: CinemaCorrections) -> CinemaCorrections {
    a.merging(b) { first, second in
        first.updatedAt >= second.updatedAt ? first : second
    }
}

extension CinemaLocation {
    public static func automatic(city: String, cinema: String, candidates: [Self]) -> Self? {
        let aliases = regionAliases(for: city)
        let local: [Self]
        if aliases.isEmpty {
            local = candidates
        } else {
            local = candidates.filter { candidate in
                let address = normalizedRegionText(candidate.address)
                return aliases.contains { alias in
                    !alias.isEmpty && address.contains(alias)
                }
            }
        }
        guard !local.isEmpty else {
            // 英文地址或较短的地址可能没有写出城市名，此时信任 MKLocalSearch
            // 已带城市名与区域 bias 的查询：只在候选里恰好只有一个 .same 时兜底。
            // 不过该候选地址若明确写了别的省/市（如广州的记录遇到东莞分店），仍不能误选。
            let same = candidates.filter { candidate in
                if case .same = matchCinema(cinema, among: [candidate.name]) { return true }
                return false
            }
            guard same.count == 1, let match = same.first else { return nil }
            let address = normalizedRegionText(match.address)
            return addressNamesOtherRegion(address, targetAliases: aliases) ? nil : match
        }
        var exact: [Self] = []
        var likely: [Self] = []
        for candidate in local {
            switch matchCinema(cinema, among: [candidate.name]) {
            case .same: exact.append(candidate)
            case .likely: likely.append(candidate)
            default: break
            }
        }
        let matches = exact.isEmpty ? likely : exact
        return matches.count == 1 ? matches.first : nil
    }
}

/// 常见的港澳台与海外城市中英文写法，以及 iOS 英文系统下可能返回英文地址的内地城市。
/// 每组只用于判断地址与城市是否对得上，不改变记录里展示的城市名。
private let cinemaCityAliasGroups: [[String]] = [
    ["香港", "Hong Kong", "中国香港", "中國香港", "香港特别行政区", "香港特別行政區"],
    ["澳门", "澳門", "Macau", "Macao", "澳门特别行政区", "澳門特別行政區"],
    ["台北", "臺北", "Taipei"],
    ["新北", "New Taipei"],
    ["桃园", "桃園", "Taoyuan"],
    ["台中", "臺中", "Taichung"],
    ["台南", "臺南", "Tainan"],
    ["高雄", "Kaohsiung"],
    ["新竹", "Hsinchu"],
    ["花莲", "花蓮", "Hualien"],
    ["东京", "東京", "东京都", "東京都", "Tokyo"],
    ["大阪", "Osaka"],
    ["京都", "Kyoto"],
    ["横滨", "橫濱", "Yokohama"],
    ["名古屋", "Nagoya"],
    ["札幌", "Sapporo"],
    ["福冈", "福岡", "Fukuoka"],
    ["首尔", "首爾", "서울", "Seoul"],
    ["釜山", "Busan"],
    ["新加坡", "Singapore"],
    ["曼谷", "Bangkok"],
    ["清迈", "清邁", "Chiang Mai"],
    ["吉隆坡", "Kuala Lumpur"],
    ["槟城", "檳城", "Penang"],
    ["悉尼", "雪梨", "Sydney"],
    ["墨尔本", "墨爾本", "Melbourne"],
    ["布里斯班", "Brisbane"],
    ["奥克兰", "奧克蘭", "Auckland"],
    ["伦敦", "倫敦", "London"],
    ["巴黎", "Paris"],
    ["柏林", "Berlin"],
    ["罗马", "羅馬", "Rome"],
    ["马德里", "馬德里", "Madrid"],
    ["巴塞罗那", "巴塞隆納", "Barcelona"],
    ["纽约", "紐約", "New York", "New York City"],
    ["洛杉矶", "洛杉磯", "Los Angeles"],
    ["旧金山", "舊金山", "三藩市", "San Francisco"],
    ["芝加哥", "Chicago"],
    ["西雅图", "西雅圖", "Seattle"],
    ["波士顿", "波士頓", "Boston"],
    ["华盛顿", "華盛頓", "Washington"],
    ["温哥华", "溫哥華", "Vancouver"],
    ["多伦多", "多倫多", "Toronto"],
    ["蒙特利尔", "蒙特婁", "Montreal"],
    ["迪拜", "杜拜", "Dubai"],
    ["北京", "Beijing"],
    ["上海", "Shanghai"],
    ["广州", "廣州", "Guangzhou", "Canton"],
    ["深圳", "Shenzhen"],
    ["成都", "Chengdu"],
    ["杭州", "Hangzhou"],
    ["南京", "Nanjing"],
    ["武汉", "武漢", "Wuhan"],
    ["西安", "Xi'an", "Xian"],
    ["重庆", "重慶", "Chongqing"],
    ["天津", "Tianjin"],
    ["苏州", "蘇州", "Suzhou"],
    ["厦门", "廈門", "Xiamen"],
    ["青岛", "青島", "Qingdao"],
    ["大连", "大連", "Dalian"],
    ["长沙", "長沙", "Changsha"],
    ["昆明", "Kunming"],
    ["哈尔滨", "哈爾濱", "Harbin"],
    ["沈阳", "瀋陽", "Shenyang"],
    ["郑州", "鄭州", "Zhengzhou"],
    ["济南", "濟南", "Jinan"],
    ["合肥", "Hefei"],
    ["福州", "Fuzhou"],
    ["海口", "Haikou"],
    ["三亚", "三亞", "Sanya"],
    ["贵阳", "貴陽", "Guiyang"],
    ["南宁", "南寧", "Nanning"],
    ["南昌", "Nanchang"],
    ["宁波", "寧波", "Ningbo"],
    ["无锡", "無錫", "Wuxi"],
    ["佛山", "Foshan"],
    ["珠海", "Zhuhai"],
    ["东莞", "東莞", "Dongguan"],
    ["中山", "Zhongshan"],
    ["惠州", "Huizhou"],
    ["泉州", "Quanzhou"],
    ["温州", "溫州", "Wenzhou"],
    ["常州", "Changzhou"],
    ["徐州", "Xuzhou"],
    ["烟台", "煙台", "煙臺", "Yantai"],
    ["洛阳", "洛陽", "Luoyang"],
    ["太原", "Taiyuan"],
    ["石家庄", "石家莊", "Shijiazhuang"],
    ["长春", "長春", "Changchun"],
    ["兰州", "蘭州", "Lanzhou"],
    ["乌鲁木齐", "烏魯木齊", "Urumqi"],
]

private let normalizedCinemaCityAliasGroups: [[String]] = cinemaCityAliasGroups.map {
    $0.map(normalizedRegionText)
}

private let explicitRegionMarkers = ["省", "市", "自治区", "自治州", "地区", "特别行政区", "特別行政區"]

/// 地址/城市名比较时忽略大小写、全半角、变音符号与空白，「Hong Kong」和「hongkong」同等看待。
private func normalizedRegionText(_ value: String) -> String {
    value.precomposedStringWithCompatibilityMapping
        .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                 locale: Locale(identifier: "en_US_POSIX"))
        .filter { !$0.isWhitespace }
}

private extension CinemaLocation {
    /// 城市可匹配的所有写法；支持「香港特别行政区」「台北市」「Hong Kong」等输入。
    static func regionAliases(for city: String) -> [String] {
        var name = city.trimmingCharacters(in: .whitespacesAndNewlines)
        for suffix in ["特别行政区", "特別行政區", "市"] where name.hasSuffix(suffix) && name.count > suffix.count {
            name = String(name.dropLast(suffix.count))
        }
        let key = normalizedRegionText(name)
        guard !key.isEmpty else { return [] }
        if let group = normalizedCinemaCityAliasGroups.first(where: { $0.contains(key) }) {
            return group
        }
        // 「中国香港」「东京都新宿区」这类带前后缀的写法。
        if key.count >= 2,
           let group = normalizedCinemaCityAliasGroups.first(where: { group in
               group.contains { alias in
                   alias.count >= 2 && (key.contains(alias) || alias.contains(key))
               }
           }) {
            return group
        }
        return [key]
    }

    /// 地址写了另一个城市（例如广州的记录碰到东莞的候选）时，不走同名兜底。
    static func addressNamesOtherRegion(_ address: String, targetAliases: [String]) -> Bool {
        let target = Set(targetAliases)
        if normalizedCinemaCityAliasGroups.contains(where: { group in
            group.contains { alias in
                alias.count >= 2 && address.contains(alias)
            } && group.contains { alias in
                !target.contains(alias)
            }
        }) {
            return true
        }
        return explicitRegionMarkers.contains { address.contains($0) }
    }
}
