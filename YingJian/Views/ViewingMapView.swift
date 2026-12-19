import SwiftUI
import MapKit
import MovieTrackerCore

struct ViewingMapView: View {
    let cities: [ViewingCity]
    @State private var position: MapCameraPosition = .automatic
    @State private var selected: String?
    @State private var points: [String: CLLocationCoordinate2D] = [:]
    @State private var loading = false
    @State private var retry = 0

    private var current: ViewingCity? { cities.first { $0.name == selected } }

    var body: some View {
        Group {
            if cities.isEmpty {
                ContentUnavailableView {
                    Label("还没有城市足迹", systemImage: "map")
                } description: {
                    Text("在影院详情中设置城市，就能在地图上看到观影足迹。")
                } actions: {
                    NavigationLink("去影院总览", value: ToolRoute.cinemas)
                }
            } else {
                GeometryReader { proxy in
                    if proxy.size.width > proxy.size.height || proxy.size.width >= 760 {
                        HStack(spacing: 0) {
                            map
                            panel.frame(width: min(380, proxy.size.width * 0.44))
                        }
                    } else {
                        VStack(spacing: 0) {
                            map.frame(height: proxy.size.height * 0.54)
                            panel
                        }
                    }
                }
            }
        }
        .background(Palette.background)
        .navigationTitle("观影地图")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !cities.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("显示全部城市", systemImage: "viewfinder") { focus(nil) }
                }
            }
        }
        .task(id: Lookup(names: cities.map(\.name), retry: retry)) {
            await locateCities()
        }
    }

    private var map: some View {
        Map(position: $position, interactionModes: [.pan, .zoom]) {
            ForEach(cities) { city in
                if let point = points[city.name] {
                    Annotation(city.name, coordinate: point) {
                        Button { focus(city.name) } label: {
                            Text(verbatim: String(city.visits))
                                .font(.system(.subheadline, design: .rounded, weight: .bold))
                                .frame(minWidth: 32, minHeight: 32)
                                .padding(.horizontal, 4)
                                .foregroundStyle(selected == city.name ? Color.black : Color.white)
                                .background(selected == city.name ? Palette.amber : Color(hex: 0x9A4610), in: Capsule())
                                .overlay(Capsule().stroke(.white, lineWidth: 2))
                                .shadow(color: .black.opacity(0.22), radius: 4, y: 2)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(city.name)，\(city.visits) 场")
                    }
                }
            }
        }
        .mapStyle(.standard(emphasis: .muted, pointsOfInterest: .excludingAll))
        .overlay {
            if points.isEmpty {
                Group {
                    if loading {
                        ProgressView("正在查找城市")
                    } else {
                        Button("重新查找城市", systemImage: "arrow.clockwise") { retry += 1 }
                    }
                }
                .padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
            }
        }
    }

    private var panel: some View {
        VStack(spacing: 0) {
            HStack {
                if let city = current {
                    Button("全部城市", systemImage: "chevron.left") { focus(nil) }
                        .labelStyle(.iconOnly).frame(width: 32, height: 44)
                    Text(city.name).font(.headline)
                    Spacer()
                    Text("\(city.cinemas.count) 家影院 · \(city.visits) 场").font(.subheadline)
                } else {
                    Text("\(cities.count) 座城市").font(.headline)
                    Spacer()
                    Text("\(cities.reduce(0) { $0 + $1.visits }) 场").font(.subheadline)
                }
                if loading {
                    ProgressView().controlSize(.small)
                } else if cities.contains(where: { points[$0.name] == nil }) {
                    Button("重新查找城市", systemImage: "arrow.clockwise") { retry += 1 }
                        .labelStyle(.iconOnly)
                }
            }
            .padding(.horizontal, 18).frame(minHeight: 54)
            Divider()
            ScrollView {
                LazyVStack(spacing: 0) {
                    if let city = current {
                        if points[city.name] == nil {
                            Text(loading ? "正在查找城市" : "未找到城市坐标，可在影院详情中修改城市名")
                                .font(.footnote).foregroundStyle(Palette.muted).padding(.top, 12)
                        }
                        ForEach(city.cinemas) { cinema in
                            NavigationLink(value: ToolRoute.cinema(cinema.name)) {
                                HStack(spacing: 12) {
                                    ChainBadge(chain: cinemaChain(cinema.name), date: cinema.lastDate)
                                    row(cinema.name, subtitle: "最近 \(cinema.lastDate)", visits: cinema.visits)
                                }
                                .contentShape(Rectangle())
                            }
                            Divider()
                        }
                    } else {
                        ForEach(cities) { city in
                            Button { focus(city.name) } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: points[city.name] == nil ? "mappin.slash" : "mappin.circle.fill")
                                        .font(.title2).foregroundStyle(Palette.accent)
                                    let missing = !loading && points[city.name] == nil
                                    row(city.name, subtitle: "\(city.cinemas.count) 家影院" + (missing ? " · 未找到坐标" : ""), visits: city.visits)
                                }
                                .contentShape(Rectangle())
                            }
                            Divider()
                        }
                    }
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 18)
            }
            .id(selected)
        }
        .foregroundStyle(Palette.ink)
        .background(Palette.surface)
    }

    private func row(_ title: String, subtitle: String, visits: Int) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.subheadline.weight(.medium)).multilineTextAlignment(.leading)
                Text(subtitle).font(.caption).foregroundStyle(Palette.muted)
            }
            Spacer()
            Text(verbatim: String(visits)).font(Typeface.numeral(24, weight: .regular))
            Text("场").font(.caption).foregroundStyle(Palette.muted)
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(Palette.muted)
        }
        .padding(.vertical, 12)
    }

    private func focus(_ name: String?) {
        selected = name
        let center = name.flatMap { points[$0] } ?? (name == nil && points.count == 1 ? points.values.first : nil)
        withAnimation(.easeInOut(duration: 0.35)) {
            if let center {
                position = .region(MKCoordinateRegion(center: center, latitudinalMeters: 65000, longitudinalMeters: 65000))
            } else {
                position = .automatic
            }
        }
    }

    private struct Lookup: Equatable {
        let names: [String]
        let retry: Int
    }

    private func locateCities() async {
        loading = true
        let defaults = UserDefaults.standard
        var cached = defaults.dictionary(forKey: "viewingCityCoordinates") as? [String: [Double]] ?? [:]
        points = [:]
        for city in cities {
            if let pair = cached[city.name], pair.count == 2 {
                points[city.name] = CLLocationCoordinate2D(latitude: pair[0], longitude: pair[1])
            }
        }
        focus(current?.name)
        for city in cities where points[city.name] == nil {
            guard !Task.isCancelled else { return }
            let point = try? await coordinate(for: city.name)
            guard !Task.isCancelled else { return }
            if let point {
                points[city.name] = point
                cached[city.name] = [point.latitude, point.longitude]
                defaults.set(cached, forKey: "viewingCityCoordinates")
                if selected == city.name || (selected == nil && !position.positionedByUser) {
                    focus(selected)
                }
            }
        }
        loading = false
    }

    private func coordinate(for name: String) async throws -> CLLocationCoordinate2D? {
        if #available(iOS 26, *) {
            return try await MKGeocodingRequest(addressString: name)?.mapItems.first?.location.coordinate
        } else {
            return try await CLGeocoder().geocodeAddressString(name).first?.location?.coordinate
        }
    }
}
