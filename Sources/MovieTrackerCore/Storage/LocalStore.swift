import Foundation

public final class LocalStore: @unchecked Sendable {
    private let fileURL: URL
    private let queue = DispatchQueue(label: "app.yingjian.localstore", attributes: .concurrent)

    public init(directory: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        fileURL = directory.appendingPathComponent("snapshot.json")
    }

    public func load() throws -> SyncPayload {
        try queue.sync {
            do {
                return try parseSyncPayload(Data(contentsOf: fileURL))
            } catch CocoaError.fileReadNoSuchFile {
                return .empty
            }
        }
    }

    public func save(_ payload: SyncPayload) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        let data = try encoder.encode(payload)
        try queue.sync(flags: .barrier) {
            try data.write(to: fileURL, options: .atomic)
        }
    }
}

extension LocalStore {
    /// App 默认存储路径：ApplicationSupport/YingJian/snapshot.json
    public static var appDefault: LocalStore {
        let dir = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("YingJian")
        return LocalStore(directory: dir)
    }
}
