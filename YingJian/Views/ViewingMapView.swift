import SwiftUI
import UIKit
import MapKit
import MovieTrackerCore

private enum SheetLevel: Int, CaseIterable {
    case collapsed, medium, expanded
}

private struct ScrollMetrics: Equatable {
    let atTop: Bool
    let overflows: Bool
}

private final class MapCameraStore {
    var overview: MapCamera?
    var visible: MapCamera?
    var rect: MKMapRect?
}

private struct MapCinemaPin: Identifiable {
    let site: CinemaSite
    let chain: String
    let coordinate: CLLocationCoordinate2D
    var id: String { site.id }
}

private struct MapCityPin: Identifiable {
    let city: ViewingCity
    let coordinate: CLLocationCoordinate2D
    var id: ViewingCity.ID { city.id }
}

struct ViewingMapView: View {
    let cities: [ViewingCity]
    @Environment(MovieStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var cameraStore = MapCameraStore()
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
    @State private var level: SheetLevel = .medium
    @State private var mapSize: CGSize = .zero
    @State private var points: [String: CLLocationCoordinate2D] = [:]
    @State private var loading = false
    @State private var retry = 0

    private var current: ViewingCity? { cities.first { $0.name == selected } }

    private var cinemaPins: [MapCinemaPin] {
        guard let city = cities.first(where: { $0.name == markerCity }) else { return [] }
        return sites(in: city).compactMap { site in
            guard let place = location(site) else { return nil }
            return MapCinemaPin(site: site, chain: cinemaChain(site.name), coordinate: place.coordinate)
        }
    }

    private func cityPins(hasCinemaPins: Bool) -> [MapCityPin] {
        let cityMarkers = markerCity == nil ? cities : cities.filter { $0.name == markerCity && !hasCinemaPins }
        return cityMarkers.compactMap { city in
            guard let point = points[city.name] else { return nil }
            return MapCityPin(city: city, coordinate: point)
        }
    }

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
                                .mapBackGlass()
                        }
                        .accessibilityLabel("返回全部城市")
                        .padding(12)
                    }
                }
            }
        }
        .background(MapContentPopGuard())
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
                .environment(store)
        }
        .task(id: Lookup(names: automaticSites.map(\.id), retry: retry)) {
            guard let city = current else { return }
            let batch = automaticSites
            await locator.locate(batch, center: points[city.name], store: store)
            guard !Task.isCancelled, !position.positionedByUser, let visibleRect = cameraStore.rect else { return }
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
            let collapsed = 68 + insets.bottom
            let expanded = max(collapsed, size.height - max(insets.top, 54) - 12)
            let medium = min(expanded, max(collapsed, size.height * 0.46))
            let stops = [collapsed, medium, expanded]
            let resting = stops[level.rawValue]
            let viewport = CGSize(width: size.width, height: size.height - (isFullscreen ? 0 : min(resting, medium)))
            let hasTrailingRail = insets.hasTrailingStatusRail
            let baseTop = hasTrailingRail ? max(insets.top, 16) : insets.top
            let mapTop = baseTop + (isFullscreen && current != nil ? 60 : 0)
            let mapLeading = hasTrailingRail ? max(insets.leading, 16) : insets.leading
            let mapBottom = isFullscreen ? insets.bottom : min(resting, medium)
            let mapTrailing = insets.trailing
            let mapSafeAreaInsets = EdgeInsets(
                top: mapTop,
                leading: mapLeading,
                bottom: mapBottom,
                trailing: mapTrailing
            )
            let pins = cinemaPins
            let citiesToShow = cityPins(hasCinemaPins: !pins.isEmpty)

            ZStack(alignment: .bottom) {
                ViewingMapCanvas(
                    position: $position,
                    cinemaPins: pins,
                    cityPins: citiesToShow,
                    allowsCityTap: current == nil,
                    safeAreaPadding: mapSafeAreaInsets,
                    showEmptyOverlay: points.isEmpty && current == nil,
                    loading: loading,
                    onSelectCinema: { editing = $0 },
                    onSelectCity: { focus($0) },
                    onRetry: { retry += 1 },
                    onCameraEnd: { camera, rect in
                        cameraStore.visible = camera
                        cameraStore.rect = rect
                    }
                )
                .frame(width: size.width, height: size.height)
                .task(id: viewport) {
                    guard mapSize != viewport else { return }
                    if mapSize != .zero {
                        // 等折叠或列表收放结束，再按新的可见范围取景。
                        try? await Task.sleep(for: .milliseconds(reduceMotion ? 0 : 400))
                        guard !Task.isCancelled else { return }
                        cameraStore.overview = nil
                        mapSize = viewport
                        if !position.positionedByUser { moveCamera(to: current) }
                    } else {
                        mapSize = viewport
                    }
                }

                ViewingMapSheet(
                    level: $level,
                    size: size,
                    insets: insets,
                    hasTrailingRail: hasTrailingRail,
                    isFullscreen: isFullscreen,
                    cities: cities,
                    selected: selected,
                    points: points,
                    loading: loading,
                    onSelectCity: { focus($0) },
                    onEditCinema: { editing = $0 },
                    onRetry: { retry += 1 }
                )
            }
            .frame(width: size.width, height: size.height)
            .clipped()
        }
    }

    private func focus(_ name: String?) {
        if let city = cities.first(where: { $0.name == name }) {
            cameraStore.overview = cameraStore.visible
            locator.loadCached(sites(in: city))
            selected = city.name
            moveCamera(to: city)
        } else {
            selected = nil
            if let overviewCamera = cameraStore.overview {
                animateCamera(.camera(overviewCamera))
                cameraStore.overview = nil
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

// MARK: - 独立地图画布（避免面板拖拽重绘地图）

private struct ViewingMapCanvas: View {
    @Binding var position: MapCameraPosition
    let cinemaPins: [MapCinemaPin]
    let cityPins: [MapCityPin]
    let allowsCityTap: Bool
    let safeAreaPadding: EdgeInsets
    let showEmptyOverlay: Bool
    let loading: Bool
    let onSelectCinema: (CinemaSite) -> Void
    let onSelectCity: (String) -> Void
    let onRetry: () -> Void
    let onCameraEnd: (MapCamera, MKMapRect) -> Void

    var body: some View {
        Map(position: $position, interactionModes: [.pan, .zoom]) {
            ForEach(cinemaPins) { pin in
                Annotation(pin.site.name, coordinate: pin.coordinate) {
                    Button { onSelectCinema(pin.site) } label: {
                        ChainBadge(chain: pin.chain, size: 32)
                            .drawingGroup()
                            .padding(3)
                            .background(.white, in: RoundedRectangle(cornerRadius: 10))
                            .shadow(color: .black.opacity(0.24), radius: 4, y: 2)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(pin.site.name)，\(pin.site.visits) 场，查看位置")
                }
            }
            ForEach(cityPins) { pin in
                Annotation(pin.city.name, coordinate: pin.coordinate) {
                    Button { onSelectCity(pin.city.name) } label: {
                        Text(verbatim: String(pin.city.visits))
                            .font(.system(.subheadline, design: .rounded, weight: .bold))
                            .frame(minWidth: 32, minHeight: 32)
                            .padding(.horizontal, 4)
                            .foregroundStyle(Color.white)
                            .background(Color(hex: 0x9A4610), in: Capsule())
                            .overlay(Capsule().stroke(.white, lineWidth: 2))
                            .shadow(color: .black.opacity(0.22), radius: 4, y: 2)
                    }
                    .buttonStyle(.plain)
                    .allowsHitTesting(allowsCityTap)
                    .accessibilityHidden(!allowsCityTap)
                    .accessibilityLabel("\(pin.city.name)，\(pin.city.visits) 场")
                }
            }
        }
        .safeAreaPadding(safeAreaPadding)
        .onMapCameraChange(frequency: .onEnd) { context in
            onCameraEnd(context.camera, context.rect)
        }
        .mapStyle(.standard(emphasis: .muted, pointsOfInterest: .excludingAll))
        .overlay {
            if showEmptyOverlay {
                Group {
                    if loading {
                        ProgressView("正在查找城市")
                    } else {
                        Button("重新查找城市", systemImage: "arrow.clockwise", action: onRetry)
                    }
                }
                .padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
            }
        }
    }
}

// MARK: - 独立底部面板（拖拽状态不触发地图重算）

private struct ViewingMapSheet: View {
    @Binding var level: SheetLevel
    let size: CGSize
    let insets: EdgeInsets
    let hasTrailingRail: Bool
    let isFullscreen: Bool
    let cities: [ViewingCity]
    let selected: String?
    let points: [String: CLLocationCoordinate2D]
    let loading: Bool
    let onSelectCity: (String?) -> Void
    let onEditCinema: (CinemaSite) -> Void
    let onRetry: () -> Void

    @Environment(MovieStore.self) private var store
    @Environment(RefreshRateController.self) private var refreshRate
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var dragDelta: CGFloat = 0
    @State private var isDragging = false
    @State private var listTopY: CGFloat = .greatestFiniteMagnitude
    @State private var citiesScroll = ScrollMetrics(atTop: true, overflows: false)
    @State private var cityScroll = ScrollMetrics(atTop: true, overflows: false)

    private var locator: CinemaLocator { store.cinemaLocator }
    private var current: ViewingCity? { cities.first { $0.name == selected } }

    private var snapAnimation: Animation? {
        reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.84)
    }

    private func sites(in city: ViewingCity) -> [CinemaSite] {
        city.cinemas.map { CinemaSite(city: city.name, name: $0.name, visits: $0.visits) }
    }

    private func location(_ site: CinemaSite) -> CinemaLocation? {
        store.payload.cinemaCorrections[site.id]?.location ?? locator.matches[site.id]
    }

    var body: some View {
        let collapsed = 68 + insets.bottom
        let expanded = max(collapsed, size.height - max(insets.top, 54) - 12)
        let medium = min(expanded, max(collapsed, size.height * 0.46))
        let stops = [collapsed, medium, expanded]
        let resting = stops[level.rawValue]
        let restingOffset = expanded - resting
        let maxOffset = max(0, expanded - collapsed)
        let rawOffset = restingOffset + dragDelta
        // 越界拖动使用橡皮筋阻尼，避免硬顶感
        let panelOffset: CGFloat = if rawOffset < 0 {
            rawOffset * 0.22
        } else if rawOffset > maxOffset {
            maxOffset + (rawOffset - maxOffset) * 0.22
        } else {
            rawOffset
        }
        let visibleHeight = expanded - panelOffset
        let progress = max(0, min(1, (visibleHeight - medium) / max(1, expanded - medium)))
        let rail = hasTrailingRail ? insets.trailing * progress : 0
        let scrollBottomMargin = insets.bottom + restingOffset

        ZStack {
            panelContent(nil, scrollBottomMargin: scrollBottomMargin, stops: stops)
                .opacity(current == nil ? 1 : 0)
                .offset(x: current == nil || reduceMotion ? 0 : -28)
                .allowsHitTesting(current == nil)
                .accessibilityHidden(current != nil)
            if let current {
                panelContent(current, scrollBottomMargin: scrollBottomMargin, stops: stops)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(x: 42)))
            }
        }
        .animation(.smooth(duration: reduceMotion ? 0.15 : 0.38), value: selected)
        .clipped()
        .padding(.trailing, rail)
        .frame(width: size.width, height: expanded, alignment: .top)
        .background(Palette.background)
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 22, topTrailingRadius: 22))
        .shadow(color: .black.opacity(0.12), radius: 10, y: -3)
        .offset(y: isFullscreen ? expanded + 30 : panelOffset)
        .modifier(MotionRefresh(active: isDragging))
        .allowsHitTesting(!isFullscreen)
        .accessibilityHidden(isFullscreen)
        .animation(reduceMotion ? nil : .smooth(duration: 0.36), value: isFullscreen)
        .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.5), trigger: level)
        .onChange(of: selected) { _, newValue in
            if newValue != nil {
                cityScroll = ScrollMetrics(atTop: true, overflows: false)
            }
        }
    }

    private func settlePanel(translation: CGSize, velocity: CGSize, stops: [CGFloat]) {
        let vy = velocity.height
        let nextLevel: SheetLevel
        if vy < -1300 {
            nextLevel = .expanded
        } else if vy > 1300 {
            nextLevel = .collapsed
        } else if vy < -320 {
            nextLevel = SheetLevel(rawValue: min(SheetLevel.expanded.rawValue, level.rawValue + 1)) ?? level
        } else if vy > 320 {
            nextLevel = SheetLevel(rawValue: max(SheetLevel.collapsed.rawValue, level.rawValue - 1)) ?? level
        } else {
            let currentHeight = stops[level.rawValue] - translation.height
            let nearest = SheetLevel.allCases.min {
                abs(stops[$0.rawValue] - currentHeight) < abs(stops[$1.rawValue] - currentHeight)
            } ?? level
            if nearest != level {
                nextLevel = nearest
            } else if translation.height < -28, level.rawValue < SheetLevel.expanded.rawValue {
                let gap = max(1, stops[level.rawValue + 1] - stops[level.rawValue])
                nextLevel = (-translation.height) >= gap * 0.28
                    ? (SheetLevel(rawValue: level.rawValue + 1) ?? level)
                    : level
            } else if translation.height > 28, level.rawValue > SheetLevel.collapsed.rawValue {
                let gap = max(1, stops[level.rawValue] - stops[level.rawValue - 1])
                nextLevel = translation.height >= gap * 0.28
                    ? (SheetLevel(rawValue: level.rawValue - 1) ?? level)
                    : level
            } else {
                nextLevel = level
            }
        }
        refreshRate.animate(snapAnimation) {
            level = nextLevel
            dragDelta = 0
            isDragging = false
        }
    }

    private func cyclePanelLevel() {
        let next: SheetLevel = switch level {
        case .collapsed: .medium
        case .medium: .expanded
        case .expanded: .medium
        }
        refreshRate.animate(snapAnimation) {
            level = next
            dragDelta = 0
            isDragging = false
        }
    }

    private func resizePanelHeader(_ stops: [CGFloat]) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .onChanged { value in
                isDragging = true
                dragDelta = value.translation.height
            }
            .onEnded { value in
                settlePanel(
                    translation: value.translation,
                    velocity: CGSize(width: value.velocity.width, height: value.velocity.height),
                    stops: stops
                )
            }
    }

    private func panelContent(_ city: ViewingCity?, scrollBottomMargin: CGFloat, stops: [CGFloat]) -> some View {
        let isOverview = city == nil
        let isActive = !isFullscreen && (city?.name) == selected

        return VStack(spacing: 0) {
            VStack(spacing: 0) {
                Capsule().fill(Palette.muted.opacity(0.45))
                    .frame(width: 38, height: 5)
                    .frame(maxWidth: .infinity).frame(height: 20)
                    .contentShape(Rectangle())
                    .onTapGesture { cyclePanelLevel() }
                    .accessibilityElement()
                    .accessibilityAddTraits(.isButton)
                    .accessibilityLabel(level == .expanded ? "收起列表" : "展开列表")
                HStack {
                    if let city {
                        Button("全部城市", systemImage: "chevron.left") { onSelectCity(nil) }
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
                        Button("重新查找城市", systemImage: "arrow.clockwise", action: onRetry)
                            .labelStyle(.iconOnly)
                    }
                }
                .padding(.horizontal, 18).frame(height: 48)
            }
            .contentShape(Rectangle())
            .gesture(resizePanelHeader(stops))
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
                            Button { onSelectCity(city.name) } label: {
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
            .highRefreshWhileScrolling()
            .contentMargins(.bottom, scrollBottomMargin, for: .scrollContent)
            .scrollDisabled(level == .collapsed)
            .scrollBounceBehavior(.basedOnSize)
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { minY in
                if (city?.name) == selected {
                    listTopY = minY
                }
            }
            .modifier(SheetScrollObserver(active: isActive) { metrics in
                if isOverview {
                    citiesScroll = metrics
                } else {
                    cityScroll = metrics
                }
            })
            .modifier(SheetPanModifier(
                active: isActive,
                listTopInWindow: { listTopY },
                isCollapsed: { level == .collapsed },
                canPullDownFromScroll: { isOverview ? citiesScroll.atTop : cityScroll.atTop },
                listOverflows: { isOverview ? citiesScroll.overflows : cityScroll.overflows },
                onChanged: { dy in
                    isDragging = true
                    dragDelta = dy
                },
                onEnded: { translation, velocity in
                    settlePanel(translation: translation, velocity: velocity, stops: stops)
                }
            ))
            .opacity(level == .collapsed && !isDragging ? 0 : 1)
            .accessibilityHidden(level == .collapsed)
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
            Button { onEditCinema(site) } label: {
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
}

// MARK: - 地图页面禁用 iOS 26+ 全屏侧滑返回，避免干扰双指缩放

private struct MapContentPopGuard: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Controller {
        Controller()
    }

    func updateUIViewController(_ uiViewController: Controller, context: Context) {}

    final class Controller: UIViewController {
        private weak var guardedNav: UINavigationController?
        private var previousContentPopEnabled: Bool?

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            guard #available(iOS 26.0, *),
                  let nav = navigationController,
                  let contentPop = nav.interactiveContentPopGestureRecognizer else { return }
            if previousContentPopEnabled == nil {
                previousContentPopEnabled = contentPop.isEnabled
                guardedNav = nav
            }
            contentPop.isEnabled = false
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            restore()
        }

        override func willMove(toParent parent: UIViewController?) {
            super.willMove(toParent: parent)
            if parent == nil { restore() }
        }

        private func restore() {
            guard #available(iOS 26.0, *),
                  let previous = previousContentPopEnabled else { return }
            guardedNav?.interactiveContentPopGestureRecognizer?.isEnabled = previous
            previousContentPopEnabled = nil
            guardedNav = nil
        }
    }
}

private extension View {
    /// 全屏地图返回胶囊：iOS 26 起用原生 Liquid Glass，低版本回退普通材质。
    @ViewBuilder
    func mapBackGlass() -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(.regular.interactive(), in: .capsule)
        } else {
            self.background(.regularMaterial, in: Capsule())
        }
    }
}

// MARK: - 面板原生拖拽手势与滚动联动（iOS 18+）

private struct SheetPanModifier: ViewModifier {
    var active: Bool
    var listTopInWindow: () -> CGFloat
    var isCollapsed: () -> Bool
    var canPullDownFromScroll: () -> Bool
    var listOverflows: () -> Bool
    var onChanged: (CGFloat) -> Void
    var onEnded: (CGSize, CGSize) -> Void

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.gesture(
                SheetPanGesture(
                    active: active,
                    listTopInWindow: listTopInWindow,
                    isCollapsed: isCollapsed,
                    canPullDownFromScroll: canPullDownFromScroll,
                    listOverflows: listOverflows,
                    onChanged: onChanged,
                    onEnded: onEnded
                )
            )
        } else {
            content
        }
    }
}

private struct SheetScrollObserver: ViewModifier {
    let active: Bool
    let onChange: (ScrollMetrics) -> Void

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollGeometryChange(for: ScrollMetrics.self) { geo in
                let atTop = (geo.contentOffset.y + geo.contentInsets.top) <= 2
                let visibleHeight = max(0, geo.containerSize.height - geo.contentInsets.top - geo.contentInsets.bottom)
                let overflows = geo.contentSize.height > visibleHeight + 2
                return ScrollMetrics(atTop: atTop, overflows: overflows)
            } action: { _, metrics in
                if active { onChange(metrics) }
            }
        } else {
            content
        }
    }
}

@available(iOS 18.0, *)
private struct SheetPanGesture: UIGestureRecognizerRepresentable {
    var active: Bool
    var listTopInWindow: () -> CGFloat
    var isCollapsed: () -> Bool
    var canPullDownFromScroll: () -> Bool
    var listOverflows: () -> Bool
    var onChanged: (CGFloat) -> Void
    var onEnded: (CGSize, CGSize) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var active: Bool
        var listTopInWindow: () -> CGFloat
        var isCollapsed: () -> Bool
        var canPullDownFromScroll: () -> Bool
        var listOverflows: () -> Bool
        var onChanged: (CGFloat) -> Void
        var onEnded: (CGSize, CGSize) -> Void

        init(
            active: Bool,
            listTopInWindow: @escaping () -> CGFloat,
            isCollapsed: @escaping () -> Bool,
            canPullDownFromScroll: @escaping () -> Bool,
            listOverflows: @escaping () -> Bool,
            onChanged: @escaping (CGFloat) -> Void,
            onEnded: @escaping (CGSize, CGSize) -> Void
        ) {
            self.active = active
            self.listTopInWindow = listTopInWindow
            self.isCollapsed = isCollapsed
            self.canPullDownFromScroll = canPullDownFromScroll
            self.listOverflows = listOverflows
            self.onChanged = onChanged
            self.onEnded = onEnded
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard active, !isCollapsed(), let window = touch.window else { return false }
            return touch.location(in: window).y >= listTopInWindow()
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard active,
                  !isCollapsed(),
                  let pan = gestureRecognizer as? UIPanGestureRecognizer,
                  let view = pan.view,
                  let window = view.window else { return false }
            let winY = pan.location(in: window).y
            guard winY >= listTopInWindow() else { return false }
            let v = pan.velocity(in: view)
            guard abs(v.y) > 0, abs(v.y) > abs(v.x) * 1.15 else { return false }
            return !listOverflows() || (canPullDownFromScroll() && v.y > 0)
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            false
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            // 仅与列表 ScrollView 协调，绝不拦截 MKMapView 拖拽
            active && (otherGestureRecognizer is UIPanGestureRecognizer) && (otherGestureRecognizer.view is UIScrollView)
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        Coordinator(
            active: active,
            listTopInWindow: listTopInWindow,
            isCollapsed: isCollapsed,
            canPullDownFromScroll: canPullDownFromScroll,
            listOverflows: listOverflows,
            onChanged: onChanged,
            onEnded: onEnded
        )
    }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {
        let c = context.coordinator
        c.active = active
        c.listTopInWindow = listTopInWindow
        c.isCollapsed = isCollapsed
        c.canPullDownFromScroll = canPullDownFromScroll
        c.listOverflows = listOverflows
        c.onChanged = onChanged
        c.onEnded = onEnded
        recognizer.isEnabled = active && !isCollapsed()
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        guard let view = recognizer.view else { return }
        switch recognizer.state {
        case .began, .changed:
            context.coordinator.onChanged(recognizer.translation(in: view).y)
        case .ended:
            let t = recognizer.translation(in: view)
            let v = recognizer.velocity(in: view)
            context.coordinator.onEnded(CGSize(width: t.x, height: t.y), CGSize(width: v.x, height: v.y))
        case .cancelled, .failed:
            context.coordinator.onEnded(.zero, .zero)
        default:
            break
        }
    }
}
