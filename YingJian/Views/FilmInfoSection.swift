import SwiftUI
import MovieTrackerCore

/// 详情页的影片资料：评分（TMDB；填了 OMDb Key 再加 IMDb、烂番茄、Metacritic）、类型片长、导演主演、简介，
/// 以及跳转豆瓣、IMDb、TMDB。资料按匹配到的 TMDB 影片取，只缓存在本机
struct FilmInfoSection: View {
    let record: MovieRecord
    let match: PosterMatch?

    @Environment(MovieStore.self) private var store
    @Environment(\.openURL) private var openURL
    @State private var expanded = false
    @State private var picking = false

    var body: some View {
        let films = store.filmInfo
        let info = match.flatMap { films.infos[$0.id] }
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text("影片资料").eyebrow()
                Spacer()
                Button {
                    picking = true
                } label: {
                    Label(match == nil ? "手动匹配" : "换海报", systemImage: "photo.on.rectangle.angled")
                        .font(.system(size: 13, weight: .medium))
                }
                .buttonStyle(.borderless)
            }

            if let info {
                ratings(info, extra: info.imdbID.flatMap { films.ratings[$0] })
                facts(info)
                overview(info)
            } else if match == nil {
                note("还没匹配到 TMDB 上的影片，所以没有评分和资料。可以点「手动匹配」自己找")
            } else if store.tmdbKey.isEmpty {
                note("在设置 › 海报里填写 TMDB Key 后，这里会显示评分、导演、主演和简介")
            } else if case .failed(let message)? = films.status[match!.id] {
                note("资料加载失败：\(message)")
            } else {
                placeholder
            }

            links(info)
        }
        .padding(18)
        .card(radius: 20)
        .task(id: match?.id) {
            guard let id = match?.id else { return }
            await films.load(id, tmdbKey: store.tmdbKey, omdbKey: store.omdbKey)
        }
        .sheet(isPresented: $picking) { PosterPickerSheet(title: record.title).environment(store) }
    }

    // MARK: - 评分

    @ViewBuilder
    private func ratings(_ info: FilmInfo, extra: ExternalRatings?) -> some View {
        let tiles = ratingTiles(info, extra: extra)
        if !tiles.isEmpty {
            HStack(alignment: .top, spacing: 0) {
                ForEach(Array(tiles.enumerated()), id: \.offset) { i, tile in
                    if i > 0 {
                        Rectangle().fill(Palette.hairline).frame(width: 1, height: 44)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(tile.source).eyebrow(tile.color)
                        Text(verbatim: tile.value)
                            .font(Typeface.numeral(30, weight: .regular))
                            .foregroundStyle(Palette.ink)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        if let detail = tile.detail {
                            Text(detail)
                                .font(.system(size: 10))
                                .foregroundStyle(Palette.muted)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, i > 0 ? 14 : 0)
                }
            }
        }
        if let error = store.filmInfo.ratingsError, !store.omdbKey.isEmpty {
            Text(error)
                .font(.system(size: 11))
                .foregroundStyle(.red)
        }
    }

    private struct Tile {
        let source: String
        let value: String
        let detail: String?
        let color: Color
    }

    private func ratingTiles(_ info: FilmInfo, extra: ExternalRatings?) -> [Tile] {
        var tiles: [Tile] = []
        // 评分人数太少时分数没有参考价值
        if let vote = info.voteAverage, info.voteCount >= 10 {
            tiles.append(Tile(source: "TMDB", value: String(format: "%.1f", vote),
                              detail: "\(people(info.voteCount)) 评分", color: Color(light: 0x0E7490, dark: 0x22D3EE)))
        }
        if let imdb = extra?.imdb {
            let votes = extra?.imdbVotes.flatMap { Int($0.replacingOccurrences(of: ",", with: "")) }
            tiles.append(Tile(source: "IMDb", value: imdb, detail: votes.map { "\(people($0)) 评分" },
                              color: Color(light: 0xA16207, dark: 0xF5C518)))
        }
        if let rt = extra?.rottenTomatoes {
            tiles.append(Tile(source: "烂番茄", value: rt, detail: "影评人新鲜度", color: Color(light: 0xB91C1C, dark: 0xF87171)))
        }
        if let mc = extra?.metacritic {
            tiles.append(Tile(source: "Metacritic", value: mc, detail: "媒体综合", color: Color(light: 0x15803D, dark: 0x4ADE80)))
        }
        return tiles
    }

    /// 37000 → 3.7 万人
    private func people(_ count: Int) -> String {
        count >= 10_000
            ? String(format: count >= 100_000 ? "%.0f 万人" : "%.1f 万人", Double(count) / 10_000)
            : "\(count) 人"
    }

    // MARK: - 资料

    private func facts(_ info: FilmInfo) -> some View {
        let line = [
            info.releaseYear.map(String.init),
            info.genres.isEmpty ? nil : info.genres.prefix(3).joined(separator: " / "),
            info.runtime.map(runtime),
            info.countries.isEmpty ? nil : info.countries.prefix(3).map(countryName).joined(separator: "、"),
        ].compactMap { $0 }.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 8) {
            if !line.isEmpty {
                Text(line)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Palette.ink)
            }
            if !info.directors.isEmpty { person("导演", info.directors.prefix(3).joined(separator: " / ")) }
            if !info.cast.isEmpty { person("主演", info.cast.prefix(5).joined(separator: " / ")) }
            if !info.originalTitle.isEmpty, info.originalTitle != info.title, info.originalTitle != record.title {
                person("原名", info.originalTitle)
            }
        }
    }

    private func person(_ label: String, _ names: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(Palette.muted)
                .frame(width: 30, alignment: .leading)
            Text(names)
                .font(.system(size: 13))
                .foregroundStyle(Palette.ink.opacity(0.9))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private func overview(_ info: FilmInfo) -> some View {
        if !info.overview.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                if !info.tagline.isEmpty {
                    Text(info.tagline)
                        .font(.system(size: 14, weight: .semibold, design: .serif))
                        .italic()
                        .foregroundStyle(Palette.ink)
                }
                Text(info.overview)
                    .font(.system(size: 14))
                    .lineSpacing(4)
                    .foregroundStyle(Palette.ink.opacity(0.85))
                    .lineLimit(expanded ? nil : 4)
                    .fixedSize(horizontal: false, vertical: true)
                if info.overview.count > 80 {
                    Button(expanded ? "收起" : "展开全部") {
                        withAnimation(.snappy) { expanded.toggle() }
                    }
                    .font(.system(size: 13, weight: .medium))
                    .buttonStyle(.borderless)
                }
            }
        }
    }

    private func runtime(_ minutes: Int) -> String {
        minutes >= 60 ? "\(minutes / 60) 小时 \(minutes % 60) 分" : "\(minutes) 分钟"
    }

    private func countryName(_ code: String) -> String {
        switch code {
        case "HK": "中国香港"
        case "TW": "中国台湾"
        case "MO": "中国澳门"
        default: Locale(identifier: "zh_CN").localizedString(forRegionCode: code) ?? code
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(Palette.muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var placeholder: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("TMDB 8.0  ·  3.0 万人评分")
            Text("2020 · 剧情 / 科幻 · 2 小时 10 分 · 美国")
            Text("导演 某某某 / 主演 某某某 / 某某某")
        }
        .font(.system(size: 14))
        .redacted(reason: .placeholder)
    }

    // MARK: - 跳转

    private func links(_ info: FilmInfo?) -> some View {
        HStack(spacing: 10) {
            linkButton("豆瓣", background: Color(hex: 0x2E963D), foreground: .white) {
                openURL(FilmLinks.douban(imdbID: info?.imdbID, title: record.title))
            }
            if let imdbID = info?.imdbID {
                linkButton("IMDb", background: Color(hex: 0xF5C518), foreground: .black) {
                    openURL(FilmLinks.imdb(imdbID))
                }
            }
            if let id = match?.id {
                linkButton("TMDB", background: Color(hex: 0x0D253F), foreground: Color(hex: 0x01B4E4)) {
                    openURL(FilmLinks.tmdb(id))
                }
            }
        }
    }

    private func linkButton(_ title: String, background: Color, foreground: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title).font(.system(size: 13, weight: .bold))
                Image(systemName: "arrow.up.right").font(.system(size: 10, weight: .bold))
            }
            .foregroundStyle(foreground)
            .padding(.horizontal, 13)
            .padding(.vertical, 8)
            .background(background, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("在\(title)打开")
    }
}
