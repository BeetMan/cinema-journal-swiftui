import Foundation
import UIKit

/// 票根原图本地留档：存放在 ApplicationSupport/YingJian/TicketPhotos/<recordID>.jpg。
/// 仅保存于本机（随系统 iCloud 整机备份保留，不随 WebDAV / JSON / CSV 同步）。
final class TicketPhotoStore: @unchecked Sendable {
    private let directory: URL
    private let queue = DispatchQueue(label: "app.yingjian.ticketphotos", attributes: .concurrent)
    private var cachedIDs: Set<String>

    init(directory: URL) {
        self.directory = directory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var initial = Set<String>()
        if let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            for url in files where url.pathExtension.lowercased() == "jpg" {
                initial.insert(url.deletingPathExtension().lastPathComponent)
            }
        }
        self.cachedIDs = initial
    }

    static var appDefault: TicketPhotoStore {
        let dir = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("YingJian")
            .appendingPathComponent("TicketPhotos")
        return TicketPhotoStore(directory: dir)
    }

    func fileURL(for recordID: String) -> URL {
        directory.appendingPathComponent("\(Self.safeName(recordID)).jpg")
    }

    func exists(for recordID: String) -> Bool {
        queue.sync { cachedIDs.contains(Self.safeName(recordID)) }
    }

    func allRecordIDs() -> Set<String> {
        queue.sync { cachedIDs }
    }

    func load(for recordID: String) -> UIImage? {
        let url = fileURL(for: recordID)
        return queue.sync {
            guard let data = try? Data(contentsOf: url) else { return nil }
            return UIImage(data: data)
        }
    }

    func save(_ image: UIImage, for recordID: String) throws {
        guard let data = Self.encodeJPEG(image) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let name = Self.safeName(recordID)
        let url = directory.appendingPathComponent("\(name).jpg")
        try queue.sync(flags: .barrier) {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            cachedIDs.insert(name)
        }
    }

    func delete(for recordID: String) {
        let name = Self.safeName(recordID)
        let url = directory.appendingPathComponent("\(name).jpg")
        queue.sync(flags: .barrier) {
            try? FileManager.default.removeItem(at: url)
            cachedIDs.remove(name)
        }
    }

    func summary() -> (count: Int, bytes: Int64) {
        queue.sync {
            guard let files = try? FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.fileSizeKey]
            ) else {
                return (0, 0)
            }
            var count = 0
            var total: Int64 = 0
            for url in files where url.pathExtension.lowercased() == "jpg" {
                count += 1
                if let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
                   let size = values.fileSize {
                    total += Int64(size)
                }
            }
            return (count, total)
        }
    }

    static func formatBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private static func safeName(_ recordID: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let cleaned = recordID.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
        let s = String(cleaned)
        return s.isEmpty ? "unknown" : s
    }

    private static func encodeJPEG(_ image: UIImage, maxDimension: CGFloat = 2000, quality: CGFloat = 0.82) -> Data? {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return image.jpegData(compressionQuality: quality) }
        let longest = max(size.width, size.height)
        let scale = longest > maxDimension ? maxDimension / longest : 1.0
        let target = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let rendered = UIGraphicsImageRenderer(size: target, format: format).image { _ in
            UIColor.white.setFill()
            UIRectFill(CGRect(origin: .zero, size: target))
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        return rendered.jpegData(compressionQuality: quality)
    }
}
