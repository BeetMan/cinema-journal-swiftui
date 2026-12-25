import SwiftUI
import MovieTrackerCore

/// 票根外形：圆角矩形，打孔线两端各挖一个半圆缺口
struct TicketShape: Shape {
    var stubHeight: CGFloat
    var notchRadius: CGFloat = 11
    var cornerRadius: CGFloat = 20

    func path(in rect: CGRect) -> Path {
        let body = Path(roundedRect: rect, cornerRadius: cornerRadius, style: .continuous)
        let y = rect.maxY - stubHeight
        let d = notchRadius * 2
        var notches = Path()
        notches.addEllipse(in: CGRect(x: rect.minX - notchRadius, y: y - notchRadius, width: d, height: d))
        notches.addEllipse(in: CGRect(x: rect.maxX - notchRadius, y: y - notchRadius, width: d, height: d))
        return body.subtracting(notches)
    }
}

/// 打孔虚线
struct Perforation: View {
    var body: some View {
        GeometryReader { geo in
            Path { p in
                p.move(to: CGPoint(x: 0, y: 0.5))
                p.addLine(to: CGPoint(x: geo.size.width, y: 0.5))
            }
            .stroke(Palette.muted.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4, 5]))
        }
        .frame(height: 1)
    }
}

/// 装饰条码，不可扫；算法同网页版分享卡片（canvasKit.drawBarcode）
struct Barcode: View {
    let seed: Int
    var unit: CGFloat = 0.6

    var body: some View {
        Canvas { ctx, size in
            for bar in Self.bars(seed: seed, width: size.width / unit) {
                let rect = CGRect(x: bar.x * unit, y: 0, width: bar.width * unit, height: size.height)
                ctx.fill(Path(rect), with: .foreground)
            }
        }
    }

    /// 照搬 JS 的双精度运算与 >>> 0，同一种子画出同一组条
    static func bars(seed: Int, width: CGFloat) -> [(x: CGFloat, width: CGFloat)] {
        func uint32(_ x: Double) -> Double {
            let m = x.truncatingRemainder(dividingBy: 4_294_967_296)
            return m < 0 ? m + 4_294_967_296 : m
        }
        var s = uint32(Double(seed) * 2_654_435_761)
        func rand() -> Double {
            s = uint32(s * 1_103_515_245 + 12_345)
            return s / 4_294_967_295
        }
        var bars: [(x: CGFloat, width: CGFloat)] = []
        var x: CGFloat = 0
        while x < width {
            let w = CGFloat(2 + Int(floor(rand() * 5)))
            if rand() > 0.45 { bars.append((x, w)) }
            x += w + 2
        }
        return bars
    }
}

/// 一张观影票根：上半是场次信息，打孔线下是条码和序号
struct TicketStub: View {
    let record: MovieRecord
    let ordinal: Int?
    let yearOrdinal: Int?

    private let stubHeight: CGFloat = 100

    var body: some View {
        let paper = TicketShape(stubHeight: stubHeight)
        VStack(alignment: .leading, spacing: 0) {
            details
                .padding(.horizontal, 22)
                .padding(.top, 20)
                .padding(.bottom, 24)
            ZStack(alignment: .top) {
                stub
                    .padding(.horizontal, 22)
                    .frame(height: stubHeight)
                Perforation()
                    .padding(.horizontal, 18)
            }
        }
        .background {
            ShadowPathBackground(cornerRadius: 20, opacity: 0.14, radius: 20, y: 10)
            paper.fill(Palette.surface)
        }
        .overlay(paper.stroke(Palette.hairline, lineWidth: 1))
    }

    private var details: some View {
        let film = record.formatTag
        let hall = record.hallTag
        return VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: "影见 · ADMIT ONE").eyebrow(Palette.accent)
                Spacer()
                if let days = record.daysFromToday, days > 0 {
                    Text("待看 · \(RecordDate.relative(days: days))")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Palette.accent)
                } else {
                    Text(verbatim: String(format: "No.%08ld", ticketNumber(for: record.id)))
                        .font(Typeface.mono(11))
                        .foregroundStyle(Palette.muted)
                }
            }

            field("日期", RecordDate.full(record.date), mono: true)
            field("影院", record.cinema.isEmpty ? "—" : record.cinema, secondary: record.region)
            HStack(alignment: .top, spacing: 16) {
                hallField(hall, film: film)
                field("座位", record.seat.isEmpty ? "—" : record.seat)
            }
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("制式").eyebrow()
                    if film.isEmpty {
                        Text("—").font(.system(size: 15, weight: .medium)).foregroundStyle(Palette.ink)
                    } else {
                        FormatTags(film: film, hall: nil, date: record.date, look: .tinted, parts: [.film, .sound])
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                field("票价", formatPrice(record.price, currency: record.currency), mono: true)
            }
            if let note = record.note, !note.isEmpty {
                field("备注", note)
            }
        }
    }

    /// 影厅：厅名，下面是特效厅的标签（和制式分开：特效厅也可能放普通拷贝）
    private func hallField(_ hall: SpecialHall?, film: FilmFormat) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("影厅").eyebrow()
            if !record.hall.isEmpty || hall == nil {
                Text(record.hall.isEmpty ? "—" : record.hall)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let hall {
                FormatTags(film: film, hall: hall, date: record.date, look: .tinted, parts: [.hall])
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var stub: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 7) {
                Barcode(seed: ticketNumber(for: record.id))
                    .frame(width: 140, height: 34)
                    .foregroundStyle(Palette.ink.opacity(0.85))
                Text(verbatim: String(format: "%08ld", ticketNumber(for: record.id)))
                    .font(Typeface.mono(10))
                    .tracking(2)
                    .foregroundStyle(Palette.muted)
            }
            Spacer(minLength: 0)
            if let ordinal {
                VStack(alignment: .trailing, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text("第").font(.system(size: 12)).foregroundStyle(Palette.muted)
                        Text(verbatim: String(ordinal))
                            .font(Typeface.numeral(40))
                            .foregroundStyle(Palette.ink)
                        Text("部").font(.system(size: 12)).foregroundStyle(Palette.muted)
                    }
                    if let yearOrdinal, let year = RecordDate.parts(record.date)?.year {
                        Text(verbatim: "\(year) 年第 \(yearOrdinal) 部")
                            .font(.system(size: 11))
                            .foregroundStyle(Palette.muted)
                    }
                }
            }
        }
        .padding(.top, 4)
    }

    private func field(_ label: String, _ value: String, mono: Bool = false, secondary: String = "") -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).eyebrow()
            Text(value)
                .font(mono ? Typeface.mono(15, weight: .medium) : .system(size: 15, weight: .medium))
                .foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
            if !secondary.isEmpty {
                Text(secondary).font(.system(size: 12)).foregroundStyle(Palette.muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
