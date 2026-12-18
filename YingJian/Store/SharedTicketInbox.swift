import Foundation
import UIKit

/// 主 App 与 Share Extension 共用的票根收件箱（通过 App Group 共享目录传递图片）
enum SharedTicketInbox {
    static let appGroupID = "group.app.yingjian"
    static let importURL = URL(string: "yingjian://import-ticket")!
    private static let folderName = "SharedTicketInbox"

    static var directoryURL: URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: appGroupID)?
            .appendingPathComponent(folderName, isDirectory: true)
    }

    @discardableResult
    static func enqueue(_ image: UIImage) throws -> URL {
        guard let dir = directoryURL else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSLocalizedDescriptionKey: "无法访问共享容器 \(appGroupID)"])
        }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard let data = encodeJPEG(image) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSLocalizedDescriptionKey: "无法编码分享的图片"])
        }
        let timestamp = Int64(Date().timeIntervalSince1970 * 1000)
        let name = "\(timestamp)-\(UUID().uuidString.lowercased()).jpg"
        let target = dir.appendingPathComponent(name)
        try data.write(to: target, options: .atomic)
        return target
    }

    static func dequeueAll() -> [UIImage] {
        guard let dir = directoryURL else { return [] }
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.creationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        let sorted = files
            .filter { ["jpg", "jpeg", "png", "heic"].contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }

        var images: [UIImage] = []
        for url in sorted {
            if let data = try? Data(contentsOf: url), let image = UIImage(data: data) {
                images.append(image)
            }
            try? fm.removeItem(at: url)
        }
        return images
    }

    private static func encodeJPEG(_ image: UIImage, maxDimension: CGFloat = 2200, quality: CGFloat = 0.88) -> Data? {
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
