import SwiftUI
import MovieTrackerCore

/// 新增 / 编辑观影记录。字段、联想和查重规则与网页版的录入对话框一致
struct RecordFormView: View {
    /// nil 为新增
    let editing: MovieRecord?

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
    @FocusState private var focus: Field?

    private enum Field: Hashable { case title, cinema, hall, seat, region, format, special, price, note }

    private struct DuplicateCheck {
        let draft: MovieRecord
        let existing: MovieRecord
        let keepOpen: Bool
    }

    private struct AddedNotice: Equatable {
        let title: String
        let id = UUID()
    }

    private static let ordinaryHall = "普通厅"

    init(editing: MovieRecord? = nil) {
        self.editing = editing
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
            Form {
                if let lastAdded {
                    Section {
                        Label("已添加《\(lastAdded.title)》，接着记下一张", systemImage: "checkmark.circle.fill")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Palette.accent)
                    }
                    .listRowBackground(Palette.accent.opacity(0.12))
                }

                if editing == nil {
                    Section {
                        TicketScanner(fill: fill) { showVisionSettings = true }
                            // 记下一张时换一个新的识别区
                            .id(lastAdded?.id)
                    }
                    .listRowBackground(Palette.surface)
                }

                Section("影片") {
                    TextField("片名", text: $title)
                        .font(.system(size: 20, weight: .semibold))
                        .focused($focus, equals: .title)
                        .submitLabel(.next)
                        .onSubmit { focus = .cinema }
                }
                .listRowBackground(Palette.surface)

                Section {
                    DatePicker("日期", selection: $day, displayedComponents: .date)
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
                    row("制式", text: $format, prompt: "选择或手动输入", field: .format, next: .special,
                        suggestions: formatOptions, showsSelection: true)
                    row("特效", text: $special, prompt: "普通厅留空", field: .special, next: .price,
                        suggestions: [Self.ordinaryHall] + specialHallOptions, showsSelection: true)
                } header: {
                    Text("制式")
                } footer: {
                    Text("特效：IMAX、杜比、CINITY 等特效厅的标注")
                }
                .listRowBackground(Palette.surface)

                Section("票价与备注") {
                    HStack(spacing: 14) {
                        label("票价")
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
                        label("备注")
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
            .scrollDismissesKeyboard(.interactively)
            .scrollContentBackground(.hidden)
            .background(Palette.background)
            .navigationTitle(editing == nil ? "新增记录" : "编辑记录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(editing == nil ? "添加" : "保存") { submit(keepOpen: false) }
                        .fontWeight(.semibold)
                        .disabled(!isValid)
                }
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
            // 换影院时带出这家影院去过的地区（与网页版一致）
            .onChange(of: cinema) { _, value in
                region = store.library.regionByCinema[value.trimmed] ?? ""
            }
            .sensoryFeedback(.success, trigger: lastAdded)
            .sheet(isPresented: $showVisionSettings) {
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
        .task {
            if editing == nil { focus = .title }
        }
    }

    // MARK: - Rows

    private func label(_ text: String) -> some View {
        Text(text)
            .foregroundStyle(Palette.muted)
            .frame(width: 36, alignment: .leading)
    }

    /// 一行输入框，下方是可点选的候选
    private func row(
        _ name: String,
        text: Binding<String>,
        prompt: String,
        field: Field,
        next: Field,
        suggestions: [String] = [],
        showsSelection: Bool = false
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                label(name)
                TextField(name, text: text, prompt: Text(prompt))
                    .focused($focus, equals: field)
                    .submitLabel(.next)
                    .onSubmit { focus = next }
            }
            if !suggestions.isEmpty {
                ChipRow(
                    options: suggestions,
                    selected: showsSelection ? selection(for: field, text: text.wrappedValue) : nil
                ) { picked in
                    text.wrappedValue = picked == Self.ordinaryHall ? "" : picked
                }
                .padding(.leading, 50)
            }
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

    // MARK: - 识别

    /// 认出的内容填进表单：认不出的栏不动，免得把已经填好的清掉；返回填了哪些栏
    private func fill(_ draft: TicketDraft) -> [String] {
        if !draft.title.isEmpty { title = draft.title }
        if let date = RecordDate.pickerDate(draft.date) {
            day = date
            dayUnknown = RecordDate.parts(draft.date)?.day == nil
        }
        // 影院改了会按去过的记录带出地区（onChange）
        if !draft.cinema.isEmpty { cinema = knownCinema(draft.cinema) }
        if !draft.hall.isEmpty { hall = draft.hall }
        if !draft.seat.isEmpty { seat = draft.seat }
        format = draft.format
        if let price = draft.price { priceText = Self.priceText(price) }
        currency = draft.currency
        if let special = draft.special { self.special = special }
        if let note = draft.note { self.note = note }
        focus = nil
        return draft.filledFields
    }

    /// 认出的影院和去过的某家只差全半角、大小写、空格时，用去过的写法，免得同一家记成两个名字
    private func knownCinema(_ name: String) -> String {
        let key = comparableName(name)
        return store.library.cinemas.first { comparableName($0) == key } ?? name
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
        var r = editing ?? MovieRecord(title: "", date: "")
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
        if editing == nil, let existing = store.library.duplicate(title: draft.title, date: draft.date) {
            duplicate = DuplicateCheck(draft: draft, existing: existing, keepOpen: keepOpen)
            return
        }
        commit(draft, keepOpen: keepOpen)
    }

    private func commit(_ draft: MovieRecord, keepOpen: Bool) {
        if editing == nil { store.add(draft) } else { store.update(draft) }
        guard keepOpen else {
            dismiss()
            return
        }
        // 连续录入：清空成下一张票的空白表单，日期回到今天（与网页版一致）
        lastAdded = AddedNotice(title: draft.title)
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

// MARK: - 候选

private struct ChipRow: View {
    let options: [String]
    /// 制式这类固定选项会高亮当前值；联想类为 nil
    let selected: String?
    let pick: (String) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(options, id: \.self) { option in
                    Button(option) { pick(option) }
                        .buttonStyle(ChipStyle(isSelected: option == selected))
                }
            }
        }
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
