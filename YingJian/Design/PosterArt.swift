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
    private let urlCache: URLCache
    private let session: URLSession
    private let prefetchSession: URLSession
    private let inFlightLock = NSLock()
    private var inFlight: [URL: Task<UIImage?, Never>] = [:]

    private init() {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Posters")
        let cache = URLCache(memoryCapacity: 16 << 20, diskCapacity: 512 << 20, directory: dir)
        urlCache = cache

        let config = URLSessionConfiguration.default
        config.urlCache = cache
        // 海报地址按内容寻址、不会变：有缓存就直接用
        config.requestCachePolicy = .returnCacheDataElseLoad
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 30
        config.httpMaximumConnectionsPerHost = 6
        session = URLSession(configuration: config)

        let pConfig = URLSessionConfiguration.default
        pConfig.urlCache = cache
        pConfig.requestCachePolicy = .returnCacheDataElseLoad
        pConfig.timeoutIntervalForRequest = 12
        pConfig.timeoutIntervalForResource = 20
        pConfig.httpMaximumConnectionsPerHost = 2
        prefetchSession = URLSession(configuration: pConfig)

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
        if base == nil {
            base = await loadBestDiskCached(for: path)
        }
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
        if let xl = Self.url(path, size: "w780"), let hit = cached(xl) { return hit }
        if let large = Self.url(path, size: "w500"), let hit = cached(large) { return hit }
        if let small = Self.url(path, size: "w342"), let hit = cached(small) { return hit }
        return nil
    }

    /// 直接读取磁盘缓存并后台解码，不进入 URLSession 网络队列，避免被预加载饿死。
    func loadFromDiskCache(_ url: URL) async -> UIImage? {
        if let hit = cached(url) { return hit }
        let cache = urlCache
        let request = URLRequest(url: url)
        guard let data = cache.cachedResponse(for: request)?.data else { return nil }
        let decoded = await Task.detached(priority: .userInitiated) { () -> UIImage? in
            guard let raw = UIImage(data: data) else { return nil }
            return await raw.byPreparingForDisplay() ?? raw
        }.value
        if let decoded {
            store(decoded, for: url)
        }
        return decoded
    }

    /// 按 w780 -> w500 -> w342 顺序查找内存或磁盘缓存。
    func loadBestDiskCached(for path: String?) async -> UIImage? {
        guard let path else { return nil }
        if let hit = bestCachedImage(for: path) { return hit }
        for size in ["w780", "w500", "w342"] {
            if let url = Self.url(path, size: size), let hit = await loadFromDiskCache(url) {
                return hit
            }
        }
        return nil
    }

    func load(_ url: URL) async -> UIImage? {
        if let hit = cached(url) { return hit }
        if let disk = await loadFromDiskCache(url) { return disk }

        let task: Task<UIImage?, Never>
        inFlightLock.lock()
        if let existing = inFlight[url] {
            task = existing
            inFlightLock.unlock()
        } else {
            let newTask = Task.detached(priority: .userInitiated) { [weak self] () -> UIImage? in
                guard let self else { return nil }
                defer {
                    self.inFlightLock.lock()
                    self.inFlight.removeValue(forKey: url)
                    self.inFlightLock.unlock()
                }
                guard let result = try? await self.session.data(from: url),
                      (result.1 as? HTTPURLResponse)?.statusCode == 200,
                      let raw = UIImage(data: result.0) else { return nil }
                let image = await raw.byPreparingForDisplay() ?? raw
                self.store(image, for: url)
                return image
            }
            inFlight[url] = newTask
            task = newTask
            inFlightLock.unlock()
        }
        return await task.value
    }

    /// 可取消的后台预加载：走独立低并发连接池，绝不阻塞前台可见海报请求。
    func prefetch(_ url: URL) async {
        guard !Task.isCancelled, cached(url) == nil else { return }
        if urlCache.cachedResponse(for: URLRequest(url: url)) != nil {
            guard !Task.isCancelled else { return }
            _ = await loadFromDiskCache(url)
            return
        }
        guard let result = try? await prefetchSession.data(from: url),
              !Task.isCancelled,
              (result.1 as? HTTPURLResponse)?.statusCode == 200,
              let raw = UIImage(data: result.0) else { return }
        let image = await raw.byPreparingForDisplay() ?? raw
        guard !Task.isCancelled else { return }
        store(image, for: url)
    }

    private func store(_ image: UIImage, for url: URL) {
        let pixels = image.size.width * image.scale * image.size.height * image.scale
        memory.setObject(image, forKey: url as NSURL, cost: Int(pixels * 4))
    }
}

/// 单叶 UIImageView 承载左圆右直海报，走原生 maskedCorners，零离屏遮罩 pass。
private struct LeftRoundedImageView: UIViewRepresentable {
    let image: UIImage
    let cornerRadius: CGFloat

    func makeUIView(context: Context) -> UIImageView {
        let view = UIImageView()
        view.contentMode = .scaleAspectFill
        view.clipsToBounds = true
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        view.setContentHuggingPriority(.defaultLow, for: .vertical)
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        view.layer.cornerCurve = .continuous
        view.layer.maskedCorners = [.layerMinXMinYCorner, .layerMinXMaxYCorner]
        view.layer.cornerRadius = cornerRadius
        view.image = image
        return view
    }

    func updateUIView(_ uiView: UIImageView, context: Context) {
        if uiView.image !== image {
            uiView.image = image
        }
        if uiView.layer.cornerRadius != cornerRadius {
            uiView.layer.cornerRadius = cornerRadius
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIImageView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }
}

/// 海报：加载中显示底色，没有海报或加载失败时显示由片名生成的文字海报
struct PosterArt: View {
    let path: String?
    let title: String
    var size = "w342"
    var leftRoundedRadius: CGFloat? = nil

    @State private var loaded: Loaded?
    @State private var fallback: Loaded?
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
        if let hit = PosterLoader.shared.cached(small) { return hit }
        if let fallback, fallback.url == small { return fallback.image }
        return nil
    }

    var body: some View {
        ZStack {
            if let image {
                if let r = leftRoundedRadius {
                    LeftRoundedImageView(image: image, cornerRadius: r)
                        .transition(.opacity)
                } else {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .transition(.opacity)
                }
            } else if url == nil || url == failedURL {
                if let r = leftRoundedRadius {
                    TypographicPoster(title: title)
                        .clipShape(UnevenRoundedRectangle(
                            topLeadingRadius: r, bottomLeadingRadius: r,
                            bottomTrailingRadius: 0, topTrailingRadius: 0,
                            style: .continuous
                        ))
                } else {
                    TypographicPoster(title: title)
                }
            } else {
                if let r = leftRoundedRadius {
                    UnevenRoundedRectangle(
                        topLeadingRadius: r, bottomLeadingRadius: r,
                        bottomTrailingRadius: 0, topTrailingRadius: 0,
                        style: .continuous
                    )
                    .fill(Palette.hairline)
                } else {
                    Palette.hairline
                }
            }
        }
        // 出现时运行，离开屏幕时取消，再出现时重新运行
        .task(id: url) {
            guard let url, loaded?.url != url else { return }
            if let hit = PosterLoader.shared.cached(url) {
                loaded = Loaded(url: url, image: hit)
                return
            }
            if size != "w342", let path, let small = PosterLoader.url(path, size: "w342"),
               PosterLoader.shared.cached(small) == nil,
               let diskSmall = await PosterLoader.shared.loadFromDiskCache(small),
               !Task.isCancelled {
                fallback = Loaded(url: small, image: diskSmall)
            }
            if let image = await PosterLoader.shared.load(url) {
                guard !Task.isCancelled else { return }
                if fallback == nil {
                    withAnimation(.easeOut(duration: 0.25)) { loaded = Loaded(url: url, image: image) }
                } else {
                    loaded = Loaded(url: url, image: image)
                }
            } else if !Task.isCancelled && fallback == nil {
                failedURL = url
            }
        }
        // 懒加载网格会保留滑出屏幕的格子的状态，这里放掉图片，只留按字节限额的缓存
        .onDisappear {
            loaded = nil
            fallback = nil
        }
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
