import SwiftUI
import MapKit
import MovieTrackerCore

struct ViewingMapView: View {
    let cities: [ViewingCity]
    @Environment(MovieStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var overviewCamera: MapCamera?
    @State private var visibleCamera: MapCamera?
    @State private var visibleRect: MKMapRect?
    @State private var markerCity: String?
    @State private var editing: CinemaSite?
    private var locator: CinemaLocator { store.cinemaLocator }

    private func sites(in city: ViewingCity) -> [CinemaSite] {
        city.cinemas.map { CinemaSite(city: city.name, name: $0.name, visits: $0.visits) }
    }

    private var sites: [CinemaSite] { current.map(sites(in:)) ?? [] }

    private var automaticSites: [CinemaSite] {
        sites.filter { store.payload.cinemaCorrections[$0.id]?.location == nil }
    }

    private func location(_ site: CinemaSite) -> CinemaLocation? {
        store.payload.cinemaCorrections[site.id]?.location ?? locator.matches[site.id]
    }

    @State private var position: MapCameraPosition = .automatic
    @State private var selected: String?
    @State private var isFullscreen = false
    @State private var mapSize: CGSize = .zero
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
                GeometryReader { bounds in
                    mapLayout(insets: bounds.safeAreaInsets)
                        .ignoresSafeArea(.container)
                }
                .overlay(alignment: .topLeading) {
                    if isFullscreen, let current {
                        Button { focus(nil) } label: {
                            Label(current.name, systemImage: "chevron.left")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Palette.ink)
                                .padding(.horizontal, 16)
                                .frame(minHeight: 44)
                                .background(.regularMaterial, in: Capsule())
                        }
                        .accessibilityLabel("返回全部城市")
                        .padding(12)
                    }
                }
            }
        }
        .background(Palette.background)
        .toolbarBackground(.hidden, for: .navigationBar)
        .navigationTitle(cities.isEmpty ? "观影地图" : "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !cities.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { isFullscreen.toggle() } label: {
                        Image(systemName: isFullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                            .foregroundStyle(Palette.ink)
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .accessibilityLabel(isFullscreen ? "退出全屏" : "全屏地图")
                }
            }
        }
        .sheet(item: $editing) { site in
            CinemaLocationSheet(site: site, center: points[site.city])
        }
        .task(id: Lookup(names: automaticSites.map(\.id), retry: retry)) {
            guard let city = current else { return }
            let batch = automaticSites
            await locator.locate(batch, center: points[city.name], store: store)
            guard !Task.isCancelled, !position.positionedByUser, let visibleRect else { return }
            // 批量匹配结束后，仅在新标记落到视野外时调整一次。
            let pins = batch.compactMap { location($0)?.coordinate }
            if pins.contains(where: { !visibleRect.contains(MKMapPoint($0)) }) {
                moveCamera(to: city)
            }
        }
        .task(id: selected) {
            // 镜头开始移动后再切换标记，保留点按时的视觉锚点。
            if !reduceMotion { try? await Task.sleep(for: .milliseconds(200)) }
            guard !Task.isCancelled else { return }
            markerCity = selected
        }
        .onChange(of: store.payload.cinemaCorrections) { _, _ in
            if let current { moveCamera(to: current) }
        }
        .task(id: Lookup(names: cities.map(\.name), retry: retry)) {
            await locateCities()
        }
    }

    private func mapLayout(insets: EdgeInsets) -> some View {
        GeometryReader { proxy in
            let size = proxy.size
            let wide = size.width > size.height || size.width >= 760
            let rail = wide ? insets.trailing : 0
            let panelWidth = wide ? min(380 + rail, size.width * 0.48) : size.width
            let panelHeight = wide ? size.height : size.height * 0.46
            let viewport = CGSize(width: wide && !isFullscreen ? size.width - panelWidth : size.width,
                                  height: wide || isFullscreen ? size.height : size.height - panelHeight)
            ZStack(alignment: .topLeading) {
                map
                    .frame(width: viewport.width, height: viewport.height)
                    .task(id: viewport) {
                        guard mapSize != viewport else { return }
                        if mapSize != .zero {
                            // 等折叠或列表收放结束，再按新的可见范围取景。
                            try? await Task.sleep(for: .milliseconds(reduceMotion ? 0 : 400))
                            guard !Task.isCancelled else { return }
                            overviewCamera = nil
                            mapSize = viewport
                            if !position.positionedByUser { moveCamera(to: current) }
                        } else {
                            mapSize = viewport
                        }
                    }
                panel(bottomInset: insets.bottom)
                    .padding(.top, wide && rail < 44 ? insets.top : 0)
                    .padding(.trailing, rail)
                    .background(Palette.surface)
                    .frame(width: panelWidth, height: panelHeight)
                    .offset(x: wide ? size.width - (isFullscreen ? 0 : panelWidth) : 0,
                            y: wide ? 0 : size.height - (isFullscreen ? 0 : panelHeight))
                    .allowsHitTesting(!isFullscreen)
                    .accessibilityHidden(isFullscreen)
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .clipped()
            .animation(reduceMotion ? nil : .smooth(duration: 0.38), value: isFullscreen)
        }
    }

    private var markedSites: [CinemaSite] {
        guard let city = cities.first(where: { $0.name == markerCity }) else { return [] }
        return sites(in: city).filter { location($0) != nil }
    }

    private var map: some View {
        let pins = markedSites
        let cityMarkers = markerCity == nil ? cities : cities.filter { $0.name == markerCity && pins.isEmpty }
        return Map(position: $position, interactionModes: [.pan, .zoom]) {
            ForEach(pins) { site in
                if let place = location(site) {
                    Annotation(site.name, coordinate: place.coordinate) {
                        Button { editing = site } label: {
                            ChainBadge(chain: cinemaChain(site.name), size: 32)
                                .padding(3)
                                .background(.white, in: RoundedRectangle(cornerRadius: 10))
                                .shadow(color: .black.opacity(0.24), radius: 4, y: 2)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(site.name)，\(site.visits) 场，查看位置")
                    }
                }
            }
            ForEach(cityMarkers) { city in
                if let point = points[city.name] {
                    Annotation(city.name, coordinate: point) {
                        Button { focus(city.name) } label: {
                            Text(verbatim: String(city.visits))
                                .font(.system(.subheadline, design: .rounded, weight: .bold))
                                .frame(minWidth: 32, minHeight: 32)
                                .padding(.horizontal, 4)
                                .foregroundStyle(Color.white)
                                .background(Color(hex: 0x9A4610), in: Capsule())
                                .overlay(Capsule().stroke(.white, lineWidth: 2))
                                .shadow(color: .black.opacity(0.22), radius: 4, y: 2)
                        }
                        .buttonStyle(.plain)
                        .allowsHitTesting(current == nil)
                        .accessibilityHidden(current != nil)
                        .accessibilityLabel("\(city.name)，\(city.visits) 场")
                    }
                }
            }
        }
        .onMapCameraChange(frequency: .onEnd) { context in
            visibleCamera = context.camera
            visibleRect = context.rect
        }
        .mapStyle(.standard(emphasis: .muted, pointsOfInterest: .excludingAll))
        .overlay {
            if points.isEmpty && current == nil {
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

    private func panel(bottomInset: CGFloat) -> some View {
        ZStack {
            panelContent(nil, bottomInset: bottomInset)
                .opacity(current == nil ? 1 : 0)
                .offset(x: current == nil || reduceMotion ? 0 : -28)
                .allowsHitTesting(current == nil)
                .accessibilityHidden(current != nil)
            if let current {
                panelContent(current, bottomInset: bottomInset)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(x: 42)))
            }
        }
        .animation(.smooth(duration: reduceMotion ? 0.15 : 0.38), value: selected)
        .clipped()
    }

    private func panelContent(_ city: ViewingCity?, bottomInset: CGFloat) -> some View {
        VStack(spacing: 0) {
            HStack {
                if let city {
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
                    if let city {
                        if points[city.name] == nil {
                            Text(loading ? "正在查找城市" : "未找到城市坐标，可在影院详情中修改城市名")
                                .font(.footnote).foregroundStyle(Palette.muted).padding(.top, 12)
                        }
                        ForEach(sites(in: city)) { site in
                            cinemaRow(site)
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
            .contentMargins(.bottom, bottomInset, for: .scrollContent)
        }
        .foregroundStyle(Palette.ink)
        .tint(Palette.ink)
    }

    private func cinemaRow(_ site: CinemaSite) -> some View {
        let place = location(site)
        let manual = store.payload.cinemaCorrections[site.id]?.location != nil
        let pending = locator.searching == site.id
        let subtitle: String
        if let place {
            subtitle = (manual ? "已校正 · " : "") + (place.address.isEmpty ? place.name : place.address)
        } else if locator.failed.contains(site.id) {
            subtitle = "搜索失败，点右侧图标重试"
        } else if let results = locator.candidates[site.id] {
            subtitle = results.isEmpty ? "未找到影院，点右侧标点" : "有 \(results.count) 个候选，点右侧选择"
        } else {
            subtitle = pending ? "正在匹配地址…" : "等待匹配"
        }
        return HStack(spacing: 6) {
            NavigationLink(value: ToolRoute.cinema(site.name)) {
                HStack(spacing: 12) {
                    ChainBadge(chain: cinemaChain(site.name))
                    row(site.name, subtitle: subtitle, visits: site.visits)
                }
                .contentShape(Rectangle())
            }
            Button { editing = site } label: {
                Image(systemName: place == nil ? "mappin.and.ellipse" : "map.fill")
                    .foregroundStyle(Palette.accent)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("\(site.name)的位置")
        }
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
        if let city = cities.first(where: { $0.name == name }) {
            overviewCamera = visibleCamera
            locator.loadCached(sites(in: city))
            selected = city.name
            moveCamera(to: city)
        } else {
            selected = nil
            if let overviewCamera {
                animateCamera(.camera(overviewCamera))
                self.overviewCamera = nil
            } else {
                moveCamera(to: nil)
            }
        }
    }

    private func animateCamera(_ target: MapCameraPosition) {
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.65)) {
            position = target
        }
    }

    /// 用已知坐标确定目标范围，避免 MapKit 根据切换中的标记重新取景。
    private func moveCamera(to city: ViewingCity?) {
        let coordinates: [CLLocationCoordinate2D]
        let minimum: Double
        if let city {
            let pins = sites(in: city).compactMap { location($0)?.coordinate }
            coordinates = pins.isEmpty ? [points[city.name]].compactMap { $0 } : pins
            minimum = pins.isEmpty ? 65000 : 5000
        } else {
            coordinates = Array(points.values)
            minimum = 65000
        }
        guard let first = coordinates.first else { return }
        let origin = MKMapPoint(first)
        var rect = MKMapRect(origin: origin, size: MKMapSize(width: 1, height: 1))
        for coordinate in coordinates.dropFirst() {
            rect = rect.union(MKMapRect(origin: MKMapPoint(coordinate), size: MKMapSize(width: 1, height: 1)))
        }
        let span = minimum * MKMapPointsPerMeterAtLatitude(first.latitude)
        // 全览两侧多留一格标记的位置，避开 Duo 外屏右侧的系统控件。
        let width = max(rect.width * (city == nil ? 2.1 : 1.5), span)
        let height = max(rect.height * (mapSize.height < 400 ? 1.75 : 1.5), span)
        animateCamera(.rect(MKMapRect(x: rect.midX - width / 2, y: rect.midY - height / 2, width: width, height: height)))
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
        let initialCount = points.count
        if !position.positionedByUser { moveCamera(to: current) }
        for city in cities where points[city.name] == nil {
            guard !Task.isCancelled else { return }
            let point = try? await coordinate(for: city.name)
            guard !Task.isCancelled else { return }
            if let point {
                points[city.name] = point
                cached[city.name] = [point.latitude, point.longitude]
                defaults.set(cached, forKey: "viewingCityCoordinates")
                if !position.positionedByUser && (selected == city.name || (selected == nil && points.count == 1)) {
                    moveCamera(to: current)
                }
            }
        }
        if selected == nil, !position.positionedByUser, points.count > max(1, initialCount) { moveCamera(to: nil) }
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
