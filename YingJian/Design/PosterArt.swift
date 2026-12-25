import SwiftUI
import UIKit
import CoreImage
import MovieTrackerCore

/// TMDB 海报加载：内存缓存 + 磁盘缓存，加载过的海报离线也能看
final class PosterLoader: @unchecked Sendable {
    static let shared = PosterLoader()

    private let memory = NSCache<NSURL, UIImage>()
    private let backdropCache = NSCache<NSString, UIImage>()
    private let ciContext = CIContext(options: [.cacheIntermediates: false])
    private let session: URLSession

    private init() {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Posters")
        let config = URLSessionConfiguration.default
        config.urlCache = URLCache(memoryCapacity: 16 << 20, diskCapacity: 512 << 20, directory: dir)
        // 海报地址按内容寻址、不会变：有缓存就直接用
        config.requestCachePolicy = .returnCacheDataElseLoad
        session = URLSession(configuration: config)
        // 按解码后的字节数限额：一张 w342 约 0.7 MB
        memory.totalCostLimit = 96 << 20
        backdropCache.countLimit = 48
    }

    /// 仅做 O(1) 内存缓存查询，绝不在主线程同步调用 CIContext。
    func cachedBlurredBackdrop(for path: String?) -> UIImage? {
        guard let path else { return nil }
        return backdropCache.object(forKey: path as NSString)
    }

    /// 后台线程生成并缓存 48px 预模糊背景，避免打开详情页时阻塞主线程。
    func loadBlurredBackdrop(for path: String?, source: UIImage?) async -> UIImage? {
        guard let path else { return nil }
        if let hit = cachedBlurredBackdrop(for: path) { return hit }
        var base = source ?? bestCachedImage(for: path)
        if base == nil, let url = Self.url(path, size: "w342") {
            base = await load(url)
        }
        guard let cg = base?.cgImage, cg.width > 0, cg.height > 0 else { return nil }
        let context = ciContext
        let result = await Task.detached(priority: .userInitiated) { () -> UIImage? in
            let targetW: CGFloat = 48
            let targetH = max(48, (targetW * CGFloat(cg.height) / CGFloat(cg.width)).rounded())
            let scaleX = targetW / CGFloat(cg.width)
            let scaleY = targetH / CGFloat(cg.height)
            let extent = CGRect(x: 0, y: 0, width: targetW, height: targetH)
            let blurred = CIImage(cgImage: cg)
                .transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))
                .clampedToExtent()
                .applyingGaussianBlur(sigma: 7.5)
                .cropped(to: extent)
            guard let out = context.createCGImage(blurred, from: extent) else { return nil }
            return UIImage(cgImage: out)
        }.value
        if let result {
            backdropCache.setObject(result, forKey: path as NSString)
        }
        return result
    }

    static func url(_ path: String, size: String) -> URL? {
        URL(string: "https://image.tmdb.org/t/p/\(size)\(path)")
    }

    func cached(_ url: URL) -> UIImage? {
        memory.object(forKey: url as NSURL)
    }

    /// 同步读取内存中已缓存的最高清版本（用于一镜到底转场，避免飞行途中异步切换闪烁）
    func bestCachedImage(for path: String?) -> UIImage? {
        guard let path else { return nil }
        if let large = Self.url(path, size: "w500"), let hit = cached(large) { return hit }
        if let small = Self.url(path, size: "w342"), let hit = cached(small) { return hit }
        return nil
    }

    func load(_ url: URL) async -> UIImage? {
        if let hit = cached(url) { return hit }
        guard let result = try? await session.data(from: url),
              (result.1 as? HTTPURLResponse)?.statusCode == 200,
              let raw = UIImage(data: result.0) else { return nil }
        let image = await raw.byPreparingForDisplay() ?? raw
        let pixels = image.size.width * image.scale * image.size.height * image.scale
        memory.setObject(image, forKey: url as NSURL, cost: Int(pixels * 4))
        return image
    }
}

/// 海报：加载中显示底色，没有海报或加载失败时显示由片名生成的文字海报
struct PosterArt: View {
    let path: String?
    let title: String
    var size = "w342"

    @State private var loaded: Loaded?
    @State private var failedURL: URL?

    private struct Loaded {
        let url: URL
        let image: UIImage
    }

    private var url: URL? { path.flatMap { PosterLoader.url($0, size: size) } }

    private var image: UIImage? {
        guard let url else { return nil }
        // 缓存命中时不读取 loaded，出现和离屏时持有、释放同一张图不会触发重绘。
        if let hit = PosterLoader.shared.cached(url) { return hit }
        if let loaded, loaded.url == url { return loaded.image }
        // 大图还没到时先用海报墙上缓存的小图，缩放转场不会闪空白
        guard size != "w342", let path, let small = PosterLoader.url(path, size: "w342") else { return nil }
        return PosterLoader.shared.cached(small)
    }

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .transition(.opacity)
            } else if url == nil || url == failedURL {
                TypographicPoster(title: title)
            } else {
                Palette.hairline
            }
        }
        // 出现时运行，离开屏幕时取消，再出现时重新运行
        .task(id: url) {
            guard let url, loaded?.url != url else { return }
            if let hit = PosterLoader.shared.cached(url) {
                loaded = Loaded(url: url, image: hit)
            } else if let image = await PosterLoader.shared.load(url) {
                withAnimation(.easeOut(duration: 0.35)) { loaded = Loaded(url: url, image: image) }
            } else if !Task.isCancelled {
                failedURL = url
            }
        }
        // 懒加载网格会保留滑出屏幕的格子的状态，这里放掉图片，只留按字节限额的缓存
        .onDisappear { loaded = nil }
    }
}

/// 文字海报：底色由片名决定，短的中文片名竖排
struct TypographicPoster: View {
    let title: String

    var body: some View {
        GeometryReader { geo in
            let w = max(geo.size.width, 1)
            ZStack(alignment: .topLeading) {
                LinearGradient(
                    colors: [
                        Color(hue: hue, saturation: 0.36, brightness: 0.44),
                        Color(hue: hue, saturation: 0.46, brightness: 0.16),
                    ],
                    startPoint: .top, endPoint: .bottom
                )

                Group {
                    if let column = verticalColumn {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(column.enumerated()), id: \.offset) { _, ch in
                                Text(String(ch))
                            }
                        }
                        // 字多时缩小，留出底部落款的位置
                        .font(.system(size: min(w * 0.19, w * 1.15 / (CGFloat(column.count) * 1.2)),
                                      weight: .semibold, design: .serif))
                    } else {
                        Text(title)
                            .font(.system(size: w * 0.13, weight: .semibold, design: .serif))
                            .lineLimit(6)
                            .minimumScaleFactor(0.5)
                    }
                }
                .foregroundStyle(.white.opacity(0.9))
                .padding(w * 0.11)

                Text("影见")
                    .font(.system(size: max(w * 0.065, 7), weight: .medium))
                    .tracking(w * 0.03)
                    .foregroundStyle(.white.opacity(0.4))
                    .padding(w * 0.11)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            }
        }
    }

    private var hue: Double { Double(ticketNumber(for: title) % 360) / 360 }

    /// 六个字以内、全是汉字或数字的片名竖排
    private var verticalColumn: [Character]? {
        let chars = Array(title.filter { !$0.isWhitespace })
        guard (1...6).contains(chars.count), chars.allSatisfy(\.isHanOrDigit) else { return nil }
        return chars
    }
}

private extension Character {
    var isHanOrDigit: Bool {
        if isNumber { return true }
        guard let v = unicodeScalars.first?.value else { return false }
        return (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v)
    }
}
