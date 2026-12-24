import SwiftUI
import PhotosUI
import MovieTrackerCore

/// 新增 / 编辑观影记录。字段、联想和查重规则与网页版的录入对话框一致
struct RecordFormView: View {
    /// nil 为新增
    let editing: MovieRecord?
    let initialScanAction: InitialScanAction?
    let initialImage: UIImage?

    @Environment(MovieStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var title: String
    @State private var day: Date
    @State private var dayUnknown: Bool
    @State private var cinema: String
    @State private var region: String
    @State private var hall: String
    @State private var seat: String
    @State private var format: String
    @State private var special: String
    @State private var priceText: String
    @State private var currency: String
    @State private var note: String
    @State private var duplicate: DuplicateCheck?
    @State private var lastAdded: AddedNotice?
    @State private var showVisionSettings = false
    @State private var visionSettingsRevision = 0
    /// 识别用的那张图，和表单对照着看
    @State private var ticketImage: UIImage?
    @State private var saveTicketPhoto = true
    @State private var saveFailure: String?
    @State private var pendingPhoto: (draft: MovieRecord, keepOpen: Bool)?
    @State private var didReplacePhoto = false
    @State private var removedExistingPhoto = false
    @State private var loadedExistingPhoto = false
    @State private var editPhotoItem: PhotosPickerItem?
    @State private var showOriginal = false
    @State private var formWidth: CGFloat = 0
    @State private var scan: ScanState?
    /// 正在用识别结果补全的已有记录（保存时改那条，不新增）
    @State private var completing: MovieRecord?
    /// 点「补全那条」之前的表单，「改成新增」时放回去
    @State private var beforeCompleting: (form: MovieRecord, scan: ScanState)?
    @FocusState private var focus: Field?

    private enum Field: Hashable { case title, date, cinema, hall, seat, region, format, special, price, note }

    /// 识别填进表单之后的情况
    private struct ScanState {
        var grounded: GroundedTicket
        /// 识别填的栏和当时填的值：值被改过就不再算识别填的
        var filled: [Field: String]
        /// 没把握的栏
        var doubtful: Set<Field>
        /// 记过的同一场，或者只记了月份的那条
        var match: MovieRecord?
        /// 那条记录里能用这张票补上的栏
        var completable: Set<TicketField>
        /// 之前看过几次这部
        var rewatch: Int
    }

    private enum Mark { case filled, doubtful }

    /// 表单够宽（展开的 Duo 上弹出的表单约 650pt、iPad、横屏）时原图并排放在右边；
    /// 手机竖屏（合上的 Duo 约 370pt）从下面拉出半屏
    private var sideBySide: Bool { formWidth >= 600 }

    private struct DuplicateCheck {
        let draft: MovieRecord
        let existing: MovieRecord
        let keepOpen: Bool
    }

    private struct AddedNotice: Equatable {
        let title: String
        var completed = false
        let id = UUID()
    }

    private static let ordinaryHall = "普通厅"

    init(
        editing: MovieRecord? = nil,
        initialScanAction: InitialScanAction? = nil,
        initialImage: UIImage? = nil
    ) {
        self.editing = editing
        self.initialScanAction = initialScanAction
        self.initialImage = initialImage
        let r = editing
        _title = State(initialValue: r?.title ?? "")
        _day = State(initialValue: r.flatMap { RecordDate.pickerDate($0.date) } ?? .now)
        _dayUnknown = State(initialValue: r.map { RecordDate.parts($0.date)?.day == nil } ?? false)
        _cinema = State(initialValue: r?.cinema ?? "")
        _region = State(initialValue: r?.region ?? "")
        _hall = State(initialValue: r?.hall ?? "")
        _seat = State(initialValue: r?.seat ?? "")
        _format = State(initialValue: r?.format ?? "2D")
        _special = State(initialValue: r?.special ?? "")
        _priceText = State(initialValue: Self.priceText(r?.price))
        _currency = State(initialValue: r?.currency ?? "CNY")
        _note = State(initialValue: r?.note ?? "")
    }

    var body: some View {
        NavigationStack {
            HStack(spacing: 0) {
                Form {
                    if let lastAdded {
                        Section {
                            Label("已\(lastAdded.completed ? "补全" : "添加")《\(lastAdded.title)》，接着记下一张", systemImage: "checkmark.circle.fill")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(Palette.accent)
                        }
                        .listRowBackground(Palette.accent.opacity(0.12))
                    }

                    if editing == nil {
                        Section {
                            TicketScanner(
                                image: $ticketImage,
                                initialAction: initialScanAction,
                                initialImage: lastAdded == nil ? initialImage : nil,
                                settingsRevision: visionSettingsRevision,
                                fill: fill,
                                showImage: { showOriginal = true },
                                openSettings: { showVisionSettings = true }
                            )
                            // 记下一张时换一个新的识别区
                            .id(lastAdded?.id)
                            if ticketImage != nil {
                                Toggle(isOn: $saveTicketPhoto) {
                                    Label("留档票根原图", systemImage: "photo.badge.checkmark")
                                        .font(.system(size: 14))
                                }
                            }
                            scanNotes
                        }
                        .listRowBackground(Palette.surface)
                    } else {
                        ticketPhotoEditSection
                    }

                    Section("影片") {
                        HStack(spacing: 8) {
                            TextField("片名", text: $title)
                                .font(.system(size: 20, weight: .semibold))
                                .focused($focus, equals: .title)
                                .submitLabel(.next)
                                .onSubmit { focus = .cinema }
                            markView(.title)
                        }
                    }
                    .listRowBackground(Palette.surface)

                    Section {
                        DatePicker(selection: $day, displayedComponents: .date) {
                            HStack(spacing: 5) {
                                Text("日期")
                                markView(.date)
                            }
                        }
                        Toggle("只记得是哪个月", isOn: $dayUnknown)
                    } header: {
                        Text("场次")
                    } footer: {
                        if let dateHint { Text(dateHint) }
                    }
                    .listRowBackground(Palette.surface)

                    Section("影院") {
                        row("影院", text: $cinema, prompt: "输入时会联想去过的影院", field: .cinema, next: .hall,
                            suggestions: suggestions(store.library.cinemas, matching: cinema))
                        row("影厅", text: $hall, prompt: "杜比视界·全景声厅", field: .hall, next: .seat,
                            suggestions: suggestions(store.library.halls(for: cinema.trimmed), matching: hall))
                        row("座位", text: $seat, prompt: "5排13座", field: .seat, next: .region)
                        row("地区", text: $region, prompt: "去过的影院会自动带出", field: .region, next: .price,
                            suggestions: suggestions(store.library.regions, matching: region))
                    }
                    .listRowBackground(Palette.surface)

                    Section {
                        row("特效厅", text: $special, prompt: "普通厅留空", field: .special, next: .format,
                            suggestions: [Self.ordinaryHall] + specialHallOptions, showsSelection: true,
                            displayOption: Self.specialOptionLabel)
                        row("制式", text: $format, prompt: "选择或手动输入", field: .format, next: .price,
                            suggestions: formatOptions, showsSelection: true)
                    } header: {
                        Text("特效厅与制式")
                    } footer: {
                        Text("特效厅填放映的厅型，如 IMAX GT、杜比影院；制式填拷贝的版本，如 IMAX 2D、杜比视界 3D。在特效厅看普通拷贝时，特效厅照填，制式填 2D")
                    }
                    .listRowBackground(Palette.surface)

                    Section("票价与备注") {
                        HStack(spacing: 14) {
                            label("票价", .price)
                            TextField("票价", text: $priceText, prompt: Text("留空表示未知"))
                                .keyboardType(.decimalPad)
                                .focused($focus, equals: .price)
                            Picker("币种", selection: $currency) {
                                ForEach(supportedCurrencies, id: \.self) { code in
                                    Text(currencyNames[code] ?? code).tag(code)
                                }
                            }
                            .labelsHidden()
                            .fixedSize()
                        }
                        HStack(spacing: 14) {
                            label("备注", .note)
                            TextField("备注", text: $note, prompt: Text("点映 / 路演 / 配音版本…"), axis: .vertical)
                                .focused($focus, equals: .note)
                        }
                    }
                    .listRowBackground(Palette.surface)

                    if editing == nil {
                        Section {
                            Button {
                                submit(keepOpen: true)
                            } label: {
                                Label("保存并记下一张", systemImage: "plus.square.on.square")
                            }
                            .disabled(!isValid)
                        } footer: {
                            Text("连着录好几张票时用：保存这一张，表单清空后接着填下一张")
                        }
                        .listRowBackground(Palette.surface)
                    }
                }
                .highRefreshWhileScrolling()
                .scrollDismissesKeyboard(.interactively)
                .scrollContentBackground(.hidden)
                // 宽的时候原图在表单右边一栏，对照着核对
                if sideBySide, showOriginal, let ticketImage {
                    TicketImageViewer(image: ticketImage) { showOriginal = false }
                        .frame(width: min(440, formWidth * 0.42))
                        .overlay(alignment: .leading) {
                            Rectangle().fill(Palette.hairline).frame(width: 1)
                        }
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .animation(.easeOut(duration: 0.25), value: showOriginal)
            .background(Palette.background)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { formWidth = $0 }
            .navigationTitle(editing != nil ? "编辑记录" : completing != nil ? "补全记录" : "新增记录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(editing == nil && completing == nil ? "添加" : "保存") { submit(keepOpen: false) }
                        .fontWeight(.semibold)
                        .disabled(!isValid)
                }
            }
            // 窄的时候原图从下面拉出半屏，表单还能接着改（宽的时候在上面并排）
            .inspector(isPresented: Binding(
                get: { showOriginal && !sideBySide },
                set: { if !$0 { showOriginal = false } }
            )) {
                Group {
                    if let ticketImage {
                        TicketImageViewer(image: ticketImage) { showOriginal = false }
                    }
                }
                .inspectorColumnWidth(min: 260, ideal: 340, max: 520)
                .presentationDetents([.medium, .large])
                .presentationBackgroundInteraction(.enabled(upThrough: .medium))
            }
            .alert(
                "疑似重复记录",
                isPresented: Binding(get: { duplicate != nil }, set: { if !$0 { duplicate = nil } }),
                presenting: duplicate
            ) { check in
                Button("仍要添加") { commit(check.draft, keepOpen: check.keepOpen) }
                Button("返回修改", role: .cancel) {}
            } message: { check in
                let cinema = check.existing.cinema.isEmpty ? "未知影院" : check.existing.cinema
                Text("已有《\(check.existing.title)》在 \(check.existing.date)（\(cinema)）的观影记录。如果是同一天又看了一场，可以继续添加。")
            }
            .alert(
                pendingPhoto == nil ? "记录未保存" : "记录已保存，票根原图未保存",
                isPresented: Binding(get: { saveFailure != nil }, set: { if !$0 { saveFailure = nil } })
            ) {
                if let pendingPhoto {
                    Button("重试保存原图") {
                        savePhoto(pendingPhoto.draft, keepOpen: pendingPhoto.keepOpen)
                    }
                    Button("跳过原图", role: .cancel) {
                        finish(pendingPhoto.draft, keepOpen: pendingPhoto.keepOpen)
                    }
                } else {
                    Button("返回编辑", role: .cancel) {}
                }
            } message: {
                Text(saveFailure ?? "")
            }
            // 换影院时带出这家影院去过的地区（与网页版一致）；没去过的新影院用票上的城市
            .onChange(of: cinema) { _, value in
                let name = value.trimmed
                if let known = store.library.regionByCinema[name] {
                    region = known
                } else if let scan, name == scan.grounded.draft.cinema || name == scan.grounded.recognized.cinema {
                    region = scan.grounded.region
                } else {
                    region = ""
                }
            }
            .onChange(of: ticketImage) { _, image in
                if image == nil { showOriginal = false }
            }
            .onChange(of: editPhotoItem) { _, item in
                guard let item else { return }
                editPhotoItem = nil
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let picked = UIImage(data: data) {
                        ticketImage = picked
                        didReplacePhoto = true
                        removedExistingPhoto = false
                    }
                }
            }
            .onAppear {
                guard let editing, !loadedExistingPhoto else { return }
                loadedExistingPhoto = true
                ticketImage = store.loadTicketPhoto(for: editing.id)
            }
            .sensoryFeedback(.success, trigger: lastAdded)
            .sheet(isPresented: $showVisionSettings, onDismiss: {
                visionSettingsRevision += 1
            }) {
                NavigationStack {
                    VisionSettingsView()
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("完成") { showVisionSettings = false }
                                    .fontWeight(.semibold)
                            }
                        }
                }
                .tint(Palette.accent)
            }
        }
        // 弹出的表单不继承首页的强调色
        .tint(Palette.accent)
    }

    // MARK: - Rows

    private func label(_ text: String, _ field: Field? = nil) -> some View {
        Text(text)
            .foregroundStyle(Palette.muted)
            .frame(width: 54, alignment: .leading)
            .overlay(alignment: .topTrailing) {
                if let field { markView(field).offset(x: 6, y: -2) }
            }
    }

    /// 识别填的栏：圆点；没把握的：问号。改过之后就不标了
    @ViewBuilder
    private func markView(_ field: Field) -> some View {
        switch mark(field) {
        case .filled:
            Circle()
                .fill(Palette.accent.opacity(0.55))
                .frame(width: 5, height: 5)
                .accessibilityLabel("识别填的")
        case .doubtful:
            Image(systemName: "questionmark.circle.fill")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Palette.accent)
                .accessibilityLabel("识别填的，没把握，请核对")
        case nil:
            EmptyView()
        }
    }

    private func mark(_ field: Field) -> Mark? {
        guard let scan, let value = scan.filled[field], value == Self.values(makeDraft())[field] else { return nil }
        return scan.doubtful.contains(field) ? .doubtful : .filled
    }

    /// 一行输入框，下方是可点选的候选
    private func row(
        _ name: String,
        text: Binding<String>,
        prompt: String,
        field: Field,
        next: Field,
        suggestions: [String] = [],
        showsSelection: Bool = false,
        displayOption: @escaping (String) -> String = { $0 }
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                label(name, field)
                TextField(name, text: text, prompt: Text(prompt))
                    .focused($focus, equals: field)
                    .submitLabel(.next)
                    .onSubmit { focus = next }
            }
            if !suggestions.isEmpty {
                ChipRow(
                    options: suggestions,
                    selected: showsSelection ? selection(for: field, text: text.wrappedValue) : nil,
                    display: displayOption
                ) { picked in
                    text.wrappedValue = picked == Self.ordinaryHall ? "" : picked
                }
                .padding(.leading, 68)
            }
        }
    }

    private static func specialOptionLabel(_ value: String) -> String {
        switch value {
        case "IMAX Xenon": "IMAX 氙灯"
        case "IMAX COLA": "IMAX 商业激光"
        case "IMAX XT": "IMAX XT 激光"
        case "IMAX GT": "IMAX GT 激光"
        default: value
        }
    }

    private func selection(for field: Field, text: String) -> String {
        field == .special && text.trimmed.isEmpty ? Self.ordinaryHall : text.trimmed
    }

    /// 输入为空时给出最常用的几个；输入后按包含筛选，已完全匹配就收起
    private func suggestions(_ all: [String], matching text: String, limit: Int = 8) -> [String] {
        let query = text.trimmed
        if query.isEmpty { return Array(all.prefix(limit)) }
        if all.contains(query) { return [] }
        return Array(all.filter { $0.localizedCaseInsensitiveContains(query) }.prefix(limit))
    }

    // MARK: - Date

    private var dateString: String { RecordDate.string(from: day, dayUnknown: dayUnknown) }

    private var dateHint: String? {
        if dayUnknown { return "记作 \(dateString)，海报墙上只显示月份" }
        if let days = RecordDate.daysFromToday(dateString), days > 0 {
            return "\(RecordDate.relative(days: days))的场次，会标成「待看」"
        }
        return nil
    }

    private var ticketPhotoEditSection: some View {
        Section {
            if let ticketImage {
                HStack(spacing: 14) {
                    Button {
                        showOriginal = true
                    } label: {
                        Image(uiImage: ticketImage)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 50, height: 66)
                            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(Palette.hairline, lineWidth: 1)
                            }
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("查看票根原图")

                    VStack(alignment: .leading, spacing: 6) {
                        Text(didReplacePhoto ? "已替换（保存后生效）" : "已留档票根原图")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Palette.ink)
                        HStack(spacing: 14) {
                            PhotosPicker(selection: $editPhotoItem, matching: .images) {
                                Text("更换")
                                    .font(.system(size: 13, weight: .semibold))
                            }
                            .buttonStyle(.borderless)

                            Button("移除", role: .destructive) {
                                self.ticketImage = nil
                                didReplacePhoto = false
                                removedExistingPhoto = true
                            }
                            .font(.system(size: 13, weight: .medium))
                            .buttonStyle(.borderless)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 2)
            } else {
                PhotosPicker(selection: $editPhotoItem, matching: .images) {
                    Label(removedExistingPhoto ? "已标记移除（保存后生效），点此重新添加" : "添加票根原图", systemImage: "photo.on.rectangle")
                        .font(.system(size: 14))
                }
            }
        } header: {
            Text("票根原图")
        } footer: {
            Text("原图仅保存在本机，不随 WebDAV 或 JSON/CSV 同步")
        }
        .listRowBackground(Palette.surface)
    }

    // MARK: - 识别

    /// 识别结果下面的提示：记过这场、影院换成了你的写法、特效厅按以前的记录补的、哪些栏要核对
    @ViewBuilder
    private var scanNotes: some View {
        if let scan {
            if let completing {
                ScanNote(icon: "square.and.pencil", text: "在补全\(Self.dateText(completing.date))那条《\(completing.title)》，只填了它空着的栏") {
                    Button("改成新增", action: undoCompleting)
                }
            } else if let match = scan.match {
                ScanNote(icon: "doc.on.doc", text: matchText(match, scan)) {
                    if !scan.completable.isEmpty {
                        Button("补全那条") { complete(match) }
                    }
                }
            } else if scan.rewatch > 0 {
                ScanNote(icon: "repeat", text: "第 \(scan.rewatch + 1) 次看《\(scan.grounded.draft.title)》")
            }
            cinemaNote(scan)
            if scan.grounded.rememberedSpecial, mark(.special) != nil {
                ScanNote(icon: "clock.arrow.circlepath", text: "票上没写特效厅，按你以前在\(hall.trimmed)的记录填了「\(special.trimmed)」")
            }
            let doubtful = doubtfulNames
            if !doubtful.isEmpty {
                ScanNote(icon: "questionmark.circle", text: "带问号的栏没把握，请对照原图核对：\(doubtful)") {
                    if ticketImage != nil, !showOriginal {
                        Button("看原图") { showOriginal = true }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func cinemaNote(_ scan: ScanState) -> some View {
        let shown = scan.grounded.draft.cinema
        switch scan.grounded.cinemaNote {
        case .replaced(let original) where cinema.trimmed == shown:
            ScanNote(icon: "building.2", text: "影院按你记过的写法填，票上是「\(original)」") {
                Button("用票上的") { cinema = original }
            }
        case .remembered(let original) where cinema.trimmed == shown:
            ScanNote(icon: "building.2", text: "影院按你上次的改法填，票上是「\(original)」") {
                Button("用票上的") { cinema = original }
            }
        case .suggestion(let name) where cinema.trimmed == shown:
            ScanNote(icon: "building.2", text: "是不是你去过的「\(name)」？") {
                Button("是这家") { cinema = name }
            }
        default:
            EmptyView()
        }
    }

    private func matchText(_ match: MovieRecord, _ scan: ScanState) -> String {
        let missing = Self.labels(scan.completable)
        if match.date.hasSuffix("?") {
            return "记过一条\(Self.dateText(match.date))、没写哪天的《\(match.title)》，可以把这张票补进去（\(missing)）"
        }
        let place = isUnknownCinema(match.cinema) || match.cinema.isEmpty ? "" : "，\(match.cinema)"
        if missing.isEmpty {
            return "这场记过了（\(RecordDate.short(match.date))\(place)）；同一天又看了一场就照常添加"
        }
        return "这场记过了（\(RecordDate.short(match.date))\(place)），那条还缺\(missing)"
    }

    /// 提示里的日期：2018 年 7 月 8 日；没写哪天的是 2018 年 7 月。前面带空格，接在汉字后面
    private static func dateText(_ date: String) -> String {
        guard let p = RecordDate.parts(date) else { return " \(date) " }
        return p.day.map { " \(p.year) 年 \(p.month) 月 \($0) 日" } ?? " \(p.year) 年 \(p.month) 月"
    }

    private var doubtfulNames: String {
        guard let scan else { return "" }
        let names: [(Field, String)] = [
            (.title, "片名"), (.date, "日期"), (.cinema, "影院"), (.hall, "影厅"), (.seat, "座位"), (.region, "地区"),
            (.format, "制式"), (.special, "特效厅"), (.price, "票价"), (.note, "备注"),
        ]
        return names.filter { scan.doubtful.contains($0.0) && mark($0.0) == .doubtful }.map(\.1).joined(separator: "、")
    }

    /// 认出的内容按你的记录校正后填进表单：认不出的栏不动，免得把已经填好的清掉；返回认出了哪些栏
    private func fill(_ result: TicketScan) -> [String] {
        let grounded = groundTicket(result.draft, known: KnownNames(records: store.records), aliases: VisionSettings.aliases)
        if let beforeCompleting { load(beforeCompleting.form) }
        completing = nil
        beforeCompleting = nil
        var record = makeDraft()
        _ = grounded.draft.apply(to: &record, region: grounded.region, fillingGaps: false)
        load(record)
        focus = nil

        let d = grounded.draft
        var present: Set<Field> = []
        if !d.title.isEmpty { present.insert(.title) }
        if !d.date.isEmpty { present.insert(.date) }
        if !d.cinema.isEmpty { present.insert(.cinema) }
        if !d.hall.isEmpty { present.insert(.hall) }
        if !d.seat.isEmpty { present.insert(.seat) }
        if !grounded.region.isEmpty { present.insert(.region) }
        // 认不出制式时是默认的 2D，不算认出来的
        if d.format != "2D" { present.insert(.format) }
        if d.special != nil { present.insert(.special) }
        if d.price != nil { present.insert(.price) }
        if d.note != nil { present.insert(.note) }

        var doubtful = Set(d.uncertain.compactMap(Self.field(for:)))
        if case .suggestion = grounded.cinemaNote { doubtful.insert(.cinema) }

        let match = store.library.recordToComplete(title: record.title, date: record.date)
        var completable: Set<TicketField> = []
        if var copy = match {
            completable = d.apply(to: &copy, region: grounded.region, fillingGaps: true)
        }
        scan = ScanState(
            grounded: grounded,
            filled: Self.values(record).filter { present.contains($0.key) },
            doubtful: doubtful,
            match: match,
            completable: completable,
            rewatch: match == nil ? store.library.count(ofTitle: record.title) : 0
        )
        return d.filledFields
    }

    /// 改成补全那条已有记录：表单换成那条，只把它空着的栏用票上的补上
    private func complete(_ match: MovieRecord) {
        guard var state = scan else { return }
        beforeCompleting = (makeDraft(), state)
        var record = match
        let changed = state.grounded.draft.apply(to: &record, region: state.grounded.region, fillingGaps: true)
        completing = match
        load(record)
        let fields = Set(changed.compactMap(Self.field(for:)))
        state.filled = Self.values(record).filter { fields.contains($0.key) }
        scan = state
    }

    private func undoCompleting() {
        guard let beforeCompleting else { return }
        completing = nil
        load(beforeCompleting.form)
        scan = beforeCompleting.scan
        self.beforeCompleting = nil
    }

    private func load(_ r: MovieRecord) {
        title = r.title
        if let date = RecordDate.pickerDate(r.date) {
            day = date
            dayUnknown = RecordDate.parts(r.date)?.day == nil
        }
        cinema = r.cinema
        region = r.region
        hall = r.hall
        seat = r.seat
        format = r.format
        special = r.special ?? ""
        priceText = Self.priceText(r.price)
        currency = r.currency
        note = r.note ?? ""
    }

    /// 表单各栏的值，和 makeDraft 出来的一致，用来判断识别填的值有没有被改过
    private static func values(_ r: MovieRecord) -> [Field: String] {
        [
            .title: r.title, .date: r.date, .cinema: r.cinema, .hall: r.hall, .seat: r.seat, .region: r.region,
            .format: r.format, .special: r.special ?? "", .price: "\(priceText(r.price))|\(r.currency)", .note: r.note ?? "",
        ]
    }

    private static func field(for field: TicketField) -> Field? {
        switch field {
        case .title: .title
        case .date: .date
        case .format: .format
        case .cinema: .cinema
        case .hall: .hall
        case .seat: .seat
        case .price, .currency: .price
        case .note: .note
        case .special: .special
        case .city: .region
        }
    }

    private static func labels(_ fields: Set<TicketField>) -> String {
        let order: [(TicketField, String)] = [
            (.title, "片名"), (.date, "日期"), (.cinema, "影院"), (.hall, "影厅"), (.seat, "座位"), (.city, "地区"),
            (.format, "制式"), (.special, "特效厅"), (.price, "票价"), (.note, "备注"),
        ]
        return order.filter { fields.contains($0.0) }.map(\.1).joined(separator: "、")
    }

    // MARK: - Save

    private var isValid: Bool { !title.trimmed.isEmpty }

    /// 中文输入法会打出「。」和全角数字，一并换成半角再解析
    private var price: Double? {
        var t = priceText.trimmed.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? priceText.trimmed
        for mark in ["。", "｡", "，", ","] { t = t.replacingOccurrences(of: mark, with: ".") }
        return t.isEmpty ? nil : Double(t)
    }

    private func makeDraft() -> MovieRecord {
        var r = completing ?? editing ?? MovieRecord(title: "", date: "")
        r.title = title.trimmed
        r.date = dateString
        r.format = format.trimmed
        r.cinema = cinema.trimmed
        r.region = region.trimmed
        r.hall = hall.trimmed
        r.seat = seat.trimmed
        r.price = price
        r.currency = currency
        r.note = note.trimmed.nilIfEmpty
        r.special = special.trimmed.nilIfEmpty
        return r
    }

    private func submit(keepOpen: Bool) {
        let draft = makeDraft()
        if editing == nil, completing == nil, let existing = store.library.duplicate(title: draft.title, date: draft.date) {
            duplicate = DuplicateCheck(draft: draft, existing: existing, keepOpen: keepOpen)
            return
        }
        commit(draft, keepOpen: keepOpen)
    }

    private func commit(_ draft: MovieRecord, keepOpen: Bool) {
        var saved = draft
        do {
            if editing == nil, completing == nil {
                saved.id = try store.add(draft)
            } else {
                try store.update(draft)
            }
        } catch {
            saveFailure = error.localizedDescription
            return
        }
        if ticketImage != nil, didReplacePhoto || (editing == nil && saveTicketPhoto) {
            savePhoto(saved, keepOpen: keepOpen)
        } else {
            if removedExistingPhoto { store.deleteTicketPhoto(for: saved.id) }
            finish(saved, keepOpen: keepOpen)
        }
    }

    private func savePhoto(_ draft: MovieRecord, keepOpen: Bool) {
        do {
            if let ticketImage { try store.saveTicketPhoto(ticketImage, for: draft.id) }
            finish(draft, keepOpen: keepOpen)
        } catch {
            pendingPhoto = (draft, keepOpen)
            saveFailure = error.localizedDescription
        }
    }

    private func finish(_ draft: MovieRecord, keepOpen: Bool) {
        pendingPhoto = nil
        let completed = completing != nil
        // 识别结果被改过的地方记下来，下次认出同样的字直接用改后的写法（只存在本机）
        if let scan {
            var aliases = VisionSettings.aliases
            if aliases.learn(recognized: scan.grounded.recognized, saved: draft) { VisionSettings.aliases = aliases }
        }
        guard keepOpen else {
            dismiss()
            return
        }
        // 连续录入：清空成下一张票的空白表单，日期回到今天（与网页版一致）
        lastAdded = AddedNotice(title: draft.title, completed: completed)
        scan = nil
        completing = nil
        beforeCompleting = nil
        ticketImage = nil
        saveTicketPhoto = true
        didReplacePhoto = false
        removedExistingPhoto = false
        title = ""
        day = .now
        dayUnknown = false
        cinema = ""
        region = ""
        hall = ""
        seat = ""
        format = "2D"
        special = ""
        priceText = ""
        currency = "CNY"
        note = ""
        focus = .title
    }

    private static func priceText(_ price: Double?) -> String {
        guard let price else { return "" }
        return price.truncatingRemainder(dividingBy: 1) == 0 ? String(Int(price)) : String(price)
    }
}

// MARK: - 识别提示

/// 识别区下面的一行提示，右边可以带一个按钮
private struct ScanNote<Action: View>: View {
    let icon: String
    let text: String
    @ViewBuilder let action: Action

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 13))
                .foregroundStyle(Palette.accent)
                .frame(width: 18)
            Text(text)
                .font(.system(size: 13))
                .foregroundStyle(Palette.ink.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            action
                .font(.system(size: 13, weight: .semibold))
                .buttonStyle(.borderless)
        }
    }
}

extension ScanNote where Action == EmptyView {
    init(icon: String, text: String) {
        self.init(icon: icon, text: text) { EmptyView() }
    }
}

// MARK: - 候选

private struct ChipRow: View {
    let options: [String]
    /// 制式这类固定选项会高亮当前值；联想类为 nil
    let selected: String?
    var display: (String) -> String = { $0 }
    let pick: (String) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(options, id: \.self) { option in
                    Button(display(option)) { pick(option) }
                        .buttonStyle(ChipStyle(isSelected: option == selected))
                }
            }
        }
        .highRefreshWhileScrolling()
    }
}

private struct ChipStyle: ButtonStyle {
    let isSelected: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
            .lineLimit(1)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .foregroundStyle(isSelected ? Palette.accent : Palette.ink.opacity(0.78))
            .background(isSelected ? Palette.accent.opacity(0.14) : Palette.ink.opacity(0.06), in: Capsule())
            .overlay(Capsule().strokeBorder(isSelected ? Palette.accent.opacity(0.55) : .clear, lineWidth: 1))
            .opacity(configuration.isPressed ? 0.55 : 1)
            .contentShape(Capsule())
    }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
