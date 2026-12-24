import SwiftUI
import MapKit
import MovieTrackerCore

struct CinemaLocationSheet: View {
    let site: CinemaSite
    let center: CLLocationCoordinate2D?
    @Environment(MovieStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var position: MapCameraPosition = .automatic
    @State private var picked: CinemaLocation?
    @State private var query = ""
    @State private var results: [CinemaLocation]?
    @State private var busy = false
    @State private var message: String?
    @State private var pinning = false
    @State private var address = ""

    private var correction: CinemaLocation? { store.payload.cinemaCorrections[site.id]?.location }
    private var saved: CinemaLocation? { correction ?? store.cinemaLocator.matches[site.id] }
    private var candidates: [CinemaLocation] { results ?? store.cinemaLocator.candidates[site.id] ?? [] }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(site.name).font(.headline)
                        Text("\(site.city) · \(site.visits) 场").foregroundStyle(Palette.muted)
                    }
                    if let saved {
                        Button { saved.openInMaps() } label: {
                            Label("在 Apple 地图中打开", systemImage: "arrow.triangle.turn.up.right.diamond")
                        }
                    }
                    map
                        .frame(height: 230)
                        .listRowInsets(EdgeInsets())
                    if let place = picked ?? saved {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(picked != nil ? "待确认" : correction == nil ? "自动匹配" : "已手动校正")
                                .font(.caption).foregroundStyle(Palette.accent)
                            Text(place.name)
                            if pinning && picked != nil {
                                TextField("可填写街道或商场地址", text: $address)
                            } else if !place.address.isEmpty {
                                Text(place.address).font(.subheadline).foregroundStyle(Palette.muted)
                            }
                        }
                    }
                    Button(pinning ? "结束标点" : "手动标点", systemImage: "mappin.and.ellipse") {
                        pinning.toggle()
                        picked = nil
                        address = ""
                        show(saved)
                    }
                    if correction != nil {
                        Button("恢复自动匹配", role: .destructive) { save(nil) }
                    }
                } footer: {
                    Text(pinning ? "缩放地图，轻点影院所在位置，再点保存。" : "手动校正与恢复自动匹配会随观影记录同步。使用同步的设备需支持新版影院位置格式。")
                }

                if !pinning {
                    Section("搜索影院或商场") {
                        HStack {
                            TextField("影院或商场名称", text: $query)
                                .submitLabel(.search).onSubmit { search() }
                            if busy {
                                ProgressView()
                            } else {
                                Button("搜索") { search() }.buttonStyle(.borderless)
                            }
                        }
                        ForEach(Array(candidates.enumerated()), id: \.offset) { _, place in
                            Button {
                                picked = place
                                show(place)
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(place.name).foregroundStyle(Palette.ink)
                                        Text(place.address).font(.caption).foregroundStyle(Palette.muted)
                                    }
                                    Spacer()
                                    if picked == place { Image(systemName: "checkmark") }
                                }
                            }
                        }
                        if candidates.isEmpty && !busy {
                            Text("可换用商场名称搜索，或在地图上手动标点。").font(.footnote)
                        }
                    }
                }
            }
            .highRefreshWhileScrolling()
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("影院位置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        guard let picked else { return }
                        save(pinning ? CinemaLocation(name: site.name, address: address, latitude: picked.latitude, longitude: picked.longitude) : picked)
                    }
                    .disabled(picked == nil)
                }
            }
            .onAppear {
                query = site.city + " " + site.name
                show(saved)
            }
            .onChange(of: saved) { _, place in
                if picked == nil && !pinning { show(place) }
            }
            .alert("影院位置", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("好") {}
            } message: { Text(message ?? "") }
        }
        .tint(Palette.accent)
    }

    private var map: some View {
        MapReader { proxy in
            Map(position: $position, interactionModes: [.pan, .zoom]) {
                if let place = picked ?? saved {
                    Marker(place.name, coordinate: place.coordinate).tint(Palette.accent)
                }
            }
            .onTapGesture { point in
                guard pinning, let coordinate = proxy.convert(point, from: .local) else { return }
                picked = CinemaLocation(name: site.name, address: "", latitude: coordinate.latitude, longitude: coordinate.longitude)
            }
        }
    }

    private func show(_ place: CinemaLocation?) {
        guard let point = place?.coordinate ?? center else { return }
        let distance = place == nil ? 45000.0 : 1500.0
        position = .region(MKCoordinateRegion(center: point, latitudinalMeters: distance, longitudinalMeters: distance))
    }

    private func search() {
        guard !busy, !query.isEmpty else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                results = try await CinemaLocator.search(query, center: center)
            } catch {
                message = "搜索失败，\(error.localizedDescription)"
            }
        }
    }

    private func save(_ place: CinemaLocation?) {
        do {
            try store.correctLocation(place, key: site.id)
            dismiss()
        } catch {
            message = "未能保存位置，\(error.localizedDescription)"
        }
    }
}
