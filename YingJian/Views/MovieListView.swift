import SwiftUI
import MovieTrackerCore

struct MovieListView: View {
    @Environment(MovieStore.self) private var store

    var body: some View {
        Group {
            if store.records.isEmpty {
                ContentUnavailableView(
                    "还没有观影记录",
                    systemImage: "film.stack",
                    description: Text("同步一次，或手动添加第一条记录")
                )
            } else {
                List(store.records) { record in
                    MovieRowView(record: record)
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) {
                                store.delete(id: record.id)
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                }
                .listStyle(.plain)
            }
        }
    }
}

struct MovieRowView: View {
    let record: MovieRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(record.title)
                .font(.headline)
                .lineLimit(2)

            HStack(spacing: 6) {
                Label(record.date, systemImage: "calendar")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if !record.cinema.isEmpty {
                    Text("·")
                        .foregroundStyle(.tertiary)
                    Text(record.cinema)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            HStack(spacing: 6) {
                if !record.format.isEmpty {
                    formatBadge(record.format)
                }
                if let special = record.special, !special.isEmpty {
                    formatBadge(special)
                }
                if let price = record.price {
                    Text(formatPrice(price, currency: record.currency))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func formatBadge(_ text: String) -> some View {
        Text(text)
            .font(.caption2)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(.tint.opacity(0.12))
            .foregroundStyle(.tint)
            .clipShape(Capsule())
    }
}
