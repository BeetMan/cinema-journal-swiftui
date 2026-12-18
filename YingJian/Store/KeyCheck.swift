import Foundation
import MovieTrackerCore

/// 设置页「检查 Key」的结果
enum KeyCheck: Equatable {
    case idle
    case checking
    case ok(String)
    /// Key 能用，但有要留意的地方（比如今天的额度用完了）
    case warning(String)
    case failed(String)
}

/// 用填好的 Key 真的请求一次，看能不能用；都是不花额度的请求
enum KeyChecker {
    static func tmdb(_ key: String) async -> KeyCheck {
        do {
            try await TMDBClient(apiKey: key).checkKey()
            return .ok("可以用")
        } catch TMDBError.invalidAPIKey {
            // 网站上同一页还有一个很长的「读取令牌」，容易填错
            return .failed(key.hasPrefix("eyJ")
                ? "这是 v4 读取令牌，这里要填它上面那个 32 位的 API Key"
                : "TMDB 不认这个 Key，请检查后重新填写")
        } catch {
            return .failed(describe(error, service: "TMDB"))
        }
    }

    static func omdb(_ key: String) async -> KeyCheck {
        do {
            _ = try await OMDbClient(apiKey: key).ratings(imdbID: "tt0111161")
            return .ok("可以用")
        } catch OMDbError.invalidAPIKey {
            return .failed("OMDb 不认这个 Key。新申请的 Key 要先点邮件里的链接激活")
        } catch OMDbError.limitReached {
            return .warning("Key 有效，但今天的请求次数用完了，明天恢复")
        } catch {
            return .failed(describe(error, service: "OMDb"))
        }
    }

    /// 检查视觉模型 Key 并同时返回账号实际可用的模型列表，方便设置页直接点选
    static func vision(
        provider: VisionProvider,
        baseURL: String?,
        key: String,
        model: String
    ) async -> (check: KeyCheck, models: [String]) {
        let reader = TicketReader(provider: provider, baseURL: baseURL, apiKey: key, model: model)
        do {
            let models = try await reader.availableModels()
            let wanted = reader.modelName
            if wanted.isEmpty {
                return (.warning("Key 有效（共 \(models.count) 个可用模型），请在下方选择或填写模型"), models)
            }
            if models.isEmpty || models.contains(wanted) {
                return (.ok("可以用，模型 \(wanted)"), models)
            }
            return (.warning("Key 有效，但列表里没找到 \(wanted)，可在下方直接点选可用模型"), models)
        } catch let error as TicketReaderError {
            return (.failed(error.localizedDescription), [])
        } catch {
            return (.failed(describe(error, service: provider.name)), [])
        }
    }

    /// 网络错误说得具体点：TMDB 在有的网络下连不上
    static func describe(_ error: Error, service: String) -> String {
        guard let urlError = error as? URLError else { return error.localizedDescription }
        switch urlError.code {
        case .notConnectedToInternet:
            return "没有网络"
        case .timedOut:
            return "连接 \(service) 超时，换个网络再试"
        case .cannotFindHost, .cannotConnectToHost, .networkConnectionLost, .secureConnectionFailed, .dnsLookupFailed:
            return "连不上 \(service)，换个网络再试"
        default:
            return urlError.localizedDescription
        }
    }
}
