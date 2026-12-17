import Foundation

struct CloudCheckin {
    var ok: Bool
    var lessonId: String
    var classroomId: String
    var at: Int64
}

struct CloudJob {
    var status: String
    var total: Int
    var verified: Int
    var ok: Int
    var skipped: Int
}

/// 云端 AI 的答题建议：选择题用 choice + alternatives，填空题用 text。
struct AiAnswer {
    var choice: String = ""
    var alternatives: [String] = []
    var confidence: Double = 0
    var reason: String = ""
    var explain: String = ""
    var text: String = ""
}

extension Notification.Name {
    static let accountAuthChanged = Notification.Name("HyacinthusAccountAuthChanged")
}

/// 云端账号信息（/api/auth/register|login 的返回）。
struct CloudAccountInfo {
    var username: String = ""
    var token: String = ""
    var containerId: String = ""
    var containerStatus: String = ""
}

enum CloudError: LocalizedError {
    case message(String)

    var errorDescription: String? {
        switch self {
        case .message(let text): return text
        }
    }
}

/// 自建云端客户端：隐私授权、会话同步、动态码 fan-out、AI 偏好与代签结果。
final class CloudClient {
    static let shared = CloudClient()

    /// 内置默认云端地址（主机 192.168.71.62）：主端口 3000，连不上自动回退 8788。
    static let defaultBase = "http://192.168.71.62:3000"
    static let defaultFallback = "http://192.168.71.62:8788"
    /// 兜底云端地址：主地址全部连不上时尝试 172.16.0.108。
    static let backupBases = ["http://172.16.0.108:3000", "http://172.16.0.108:8788"]

    private let defaults = UserDefaults.standard
    private let session: URLSession
    private let domain: String
    private let fallback: String
    private let consentUnknown = 0
    private let consentAgree = 1
    private let consentDecline = 2

    private init() {
        // 云端地址优先用构建时注入的 CloudConfig.plist；没有注入时用内置默认 192.168.71.62。
        var builtinDomain = ""
        var builtinFallback = ""
        if let url = Bundle.main.url(forResource: "CloudConfig", withExtension: "plist"),
           let data = try? Data(contentsOf: url),
           let root = try? PropertyListSerialization.propertyList(
               from: data, options: [], format: nil) as? [String: String] {
            builtinDomain = root["domain"] ?? ""
            builtinFallback = root["fallback"] ?? ""
        }
        domain = builtinDomain.isEmpty ? Self.defaultBase : builtinDomain
        fallback = builtinFallback.isEmpty ? Self.defaultFallback : builtinFallback

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 60
        config.httpShouldSetCookies = false
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: config)
    }

    // MARK: - 授权与地址

    /// 补全协议：用户只填 `100.94.80.121:3000` 时默认按 http:// 处理，避免 unsupported URL。
    static func normalizeBase(_ raw: String) -> String {
        var url = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = url.lowercased()
        if !url.isEmpty && !lower.hasPrefix("http://") && !lower.hasPrefix("https://") {
            url = "http://" + url
        }
        while url.hasSuffix("/") { url.removeLast() }
        return url
    }

    func customBase() -> String {
        let saved = Self.normalizeBase(defaults.string(forKey: "cloudBase") ?? "")
        // 旧版本手填的公网/Tailscale 地址（100.94.80.121:3000）自动迁移到新的默认主机地址。
        if saved.contains("100.94.80.121") {
            defaults.set("", forKey: "cloudBase")
            defaults.removeObject(forKey: "cloudPreferred")
            return ""
        }
        return saved
    }

    /// 构建时注入的云端地址（CloudConfig.plist），用于在设置页预填提示。
    var builtinDomain: String { domain }

    func setCustomBase(_ value: String) {
        let url = Self.normalizeBase(value)
        defaults.set(url, forKey: "cloudBase")
        defaults.removeObject(forKey: "cloudPreferred")
    }

    var configured: Bool { !bases().isEmpty }

    private func bases() -> [String] {
        let custom = customBase()
        if !custom.isEmpty { return [custom] }
        let preferred = defaults.integer(forKey: "cloudPreferred")
        let ordered = preferred == 1 ? [fallback, domain] : [domain, fallback]
        // 兜底地址 172.16.0.108 始终排在最后，只有主地址都连不上时才会用到。
        let withBackup = ordered + Self.backupBases
        var seen = Set<String>()
        return withBackup.filter { !$0.isEmpty }
            .map { Self.normalizeBase($0) }
            .filter { seen.insert($0).inserted }
    }

    private func markPreferred(_ base: String) {
        defaults.set(base == fallback ? 1 : 0, forKey: "cloudPreferred")
    }

    // MARK: - 云端账号（注册 / 登录）

    func accountUsername() -> String { defaults.string(forKey: "accountUsername") ?? "" }

    func accountContainerId() -> String { defaults.string(forKey: "accountContainer") ?? "" }

    /// 是否已登录云端账号（登录后才允许进入主界面）。
    func isAccountLoggedIn() -> Bool {
        !(defaults.string(forKey: "accountToken") ?? "").isEmpty
            && !accountUsername().isEmpty
    }

    func logoutAccount() {
        for key in ["accountToken", "accountUsername", "accountContainer", "accountContainerStatus"] {
            defaults.removeObject(forKey: key)
        }
        NotificationCenter.default.post(name: .accountAuthChanged, object: nil)
    }

    /// 注册云端账号；服务端会为该账号新建一个容器实例保存数据。
    func registerAccount(username: String, password: String) async throws -> CloudAccountInfo {
        let root = try await request("/api/auth/register", method: "POST", token: nil,
                                     body: ["username": username, "password": password], timeout: 60)
        return saveAccount(root)
    }

    func loginAccount(username: String, password: String) async throws -> CloudAccountInfo {
        let root = try await request("/api/auth/login", method: "POST", token: nil,
                                     body: ["username": username, "password": password], timeout: 60)
        return saveAccount(root)
    }

    private func saveAccount(_ root: [String: Any]) -> CloudAccountInfo {
        var info = CloudAccountInfo()
        info.username = root.string("username")
        info.token = root.string("token")
        let container = (root["container"] as? [String: Any]) ?? [:]
        info.containerId = container.string("id")
        info.containerStatus = container.string("status")
        defaults.set(info.token, forKey: "accountToken")
        defaults.set(info.username, forKey: "accountUsername")
        defaults.set(info.containerId, forKey: "accountContainer")
        defaults.set(info.containerStatus, forKey: "accountContainerStatus")
        NotificationCenter.default.post(name: .accountAuthChanged, object: nil)
        return info
    }

    func consent(_ uid: String) -> Int {
        defaults.integer(forKey: "cloudConsent:\(uid)")
    }

    func consentAgreed(_ uid: String) -> Bool { consent(uid) == consentAgree }

    func consentDecided(_ uid: String) -> Bool { consent(uid) != consentUnknown }

    func setConsent(_ uid: String, agree: Bool) {
        defaults.set(agree ? consentAgree : consentDecline, forKey: "cloudConsent:\(uid)")
    }

    func token(_ uid: String) -> String {
        defaults.string(forKey: "cloudToken:\(uid)") ?? ""
    }

    func registered(_ uid: String) -> Bool { !token(uid).isEmpty }

    func revoke(_ uid: String) {
        defaults.set(consentDecline, forKey: "cloudConsent:\(uid)")
        defaults.removeObject(forKey: "cloudToken:\(uid)")
        defaults.removeObject(forKey: "cloudSyncError:\(uid)")
    }

    /// 撤回共享：删除服务端会话、课堂池与 AI 权限。
    func revokeServer(uid: String) async {
        guard registered(uid) else { return }
        _ = try? await request("/api/me/revoke", method: "POST", token: token(uid), body: [:])
    }

    /// 上报课堂结束，服务端收回该课堂所有扫码用户的 AI 权限。
    func reportLessonEnd(uid: String, lessonId: String) async {
        guard registered(uid), !lessonId.isEmpty else { return }
        _ = try? await request("/api/lessons/end", method: "POST",
                               token: token(uid), body: ["lessonId": lessonId])
    }

    // MARK: - 会话同步

    /// 把账号会话同步到云端。先拿本机已有的令牌去注册；如果令牌已失效
    /// （例如在另一台设备上撤回、服务端重置），丢掉旧令牌按新设备重新注册。
    func syncSession(account: Account, classroomIds: [String]) async throws {
        guard consentAgreed(account.uid) else { return }
        let existing = token(account.uid)
        if !existing.isEmpty {
            do {
                try await register(account: account, classroomIds: classroomIds, token: existing)
                if await tokenAlive(existing) {
                    defaults.removeObject(forKey: "cloudSyncError:\(account.uid)")
                    return
                }
            } catch {
                // 旧令牌同步失败：继续走下面的重新注册
            }
            defaults.removeObject(forKey: "cloudToken:\(account.uid)")
        }
        do {
            try await register(account: account, classroomIds: classroomIds, token: "")
            defaults.removeObject(forKey: "cloudSyncError:\(account.uid)")
        } catch {
            // 同步失败必须留痕：否则界面上只是「等待同步…」，实际永远进不了代签池。
            defaults.set(error.localizedDescription, forKey: "cloudSyncError:\(account.uid)")
            throw error
        }
    }

    /// 向服务端注册/更新本账号会话；token 为空表示按新设备注册（服务端发放新令牌）。
    private func register(account: Account, classroomIds: [String], token: String) async throws {
        var body: [String: Any] = [
            "userId": account.uid,
            "name": account.name,
            "cookie": account.cookie,
            "classroomIds": classroomIds.filter { !$0.isEmpty },
        ]
        if token.isEmpty { body["clientToken"] = "" }
        let root = try await request("/api/users/self-register", method: "POST",
                                     token: token, body: body)
        let newToken = root.string("clientToken")
        if !newToken.isEmpty {
            defaults.set(newToken, forKey: "cloudToken:\(account.uid)")
        }
    }

    /// 用只读接口确认令牌在服务端仍有效。
    private func tokenAlive(_ token: String) async -> Bool {
        do {
            _ = try await request("/api/me/checkin", token: token)
            return true
        } catch {
            return false
        }
    }

    /// 最近一次云端会话同步失败的原因，成功同步后清空。
    func syncError(_ uid: String) -> String {
        defaults.string(forKey: "cloudSyncError:\(uid)") ?? ""
    }

    func syncClassrooms(uid: String, classroomIds: [String]) async throws {
        guard registered(uid), !classroomIds.isEmpty else { return }
        _ = try await request("/api/me/classrooms", method: "POST", token: token(uid),
                              body: ["classroomIds": classroomIds])
    }

    func setAutoAnswer(uid: String, enabled: Bool) async throws {
        guard registered(uid) else { return }
        _ = try await request("/api/me/prefs", method: "POST", token: token(uid),
                              body: ["autoAnswer": enabled])
    }

    /// 云端 AI 答题建议：题干 + 选项（或题干图片），返回推荐选项与解析。
    func aiAnswer(uid: String, question: String, options: [String], type: String,
                  imageBase64: String, lessonId: String) async throws -> AiAnswer {
        guard registered(uid) else { throw CloudError.message("尚未开启云端共享") }
        var body: [String: Any] = [
            "mode": "answer",
            "question": question,
            "questionType": type,
            "blankNum": 1,
            "lessonId": lessonId,
            "options": options,
        ]
        if !imageBase64.isEmpty { body["image"] = imageBase64 }
        let root = try await request("/api/ai/chat", method: "POST",
                                     token: token(uid), body: body, timeout: 120)
        guard let answer = root["answer"] as? [String: Any] else {
            throw CloudError.message("AI 没有返回结果")
        }
        var result = AiAnswer()
        result.choice = (answer["choice"] as? String ?? "").trimmingCharacters(in: .whitespaces)
        result.alternatives = (answer["alternatives"] as? [String]) ?? []
        result.confidence = (answer["confidence"] as? NSNumber)?.doubleValue ?? 0
        result.reason = answer["reason"] as? String ?? ""
        result.explain = answer["explain"] as? String ?? ""
        result.text = answer["text"] as? String ?? ""
        return result
    }

    func postQr(uid: String, classroomId: String, qrContent: String) async throws -> String {
        // 扫码者本机账号没注册也要触发云端 fan-out：/api/qr 由服务端按课堂池派发，
        // 不依赖扫码者令牌。否则本机同步失败时会退化成「只签自己」。
        let root = try await request("/api/qr", method: "POST", token: token(uid),
                                     body: ["classroomId": classroomId, "qrContent": qrContent],
                                     timeout: 30)
        let jobId = root.string("jobId")
        if jobId.isEmpty { throw CloudError.message("服务端没有返回任务号") }
        return jobId
    }

    func job(uid: String, id: String) async throws -> CloudJob {
        let root = try await request("/api/jobs/\(id)", token: token(uid))
        let row = (root["job"] as? [String: Any]) ?? [:]
        return CloudJob(status: row.string("status"),
                        total: row.int("total", 0),
                        verified: row.int("verified", 0),
                        ok: row.int("ok", 0),
                        skipped: row.int("skipped", 0))
    }

    func lastCheckin(uid: String) async throws -> CloudCheckin? {
        let root = try await request("/api/me/checkin", token: token(uid))
        guard let row = root["checkin"] as? [String: Any] else { return nil }
        return CloudCheckin(ok: row["ok"] as? Bool ?? false,
                            lessonId: row.string("lessonId"),
                            classroomId: row.string("classroomId"),
                            at: (row["at"] as? NSNumber)?.int64Value ?? 0)
    }

    // MARK: - 网络

    /// 把系统网络错误翻译成用户能看懂的提示（不再直接显示 The request timed out.）。
    private static func describeNetworkError(_ error: Error) -> String {
        if let urlError = error as? URLError {
            switch urlError.code {
            case .timedOut:
                return "请求超时：云端服务器无响应。请确认服务端已更新并重启、手机能访问该地址，然后重试"
            case .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed:
                return "无法连接云端服务：请检查「云端服务地址」是否填写正确、服务是否已启动"
            case .notConnectedToInternet, .networkConnectionLost:
                return "网络不可用或连接中断，请检查网络后重试"
            case .unsupportedURL:
                return "云端服务地址格式不正确：请填写如 http://服务器IP:端口 或 https://你的域名"
            default:
                break
            }
        }
        return error.localizedDescription
    }

    private func request(_ path: String, method: String = "GET", token: String? = nil,
                         body: [String: Any]? = nil, timeout: TimeInterval = 20) async throws
        -> [String: Any] {
        var lastError: Error?
        let bases = bases()
        if bases.isEmpty { throw CloudError.message("未配置云端服务地址") }
        for base in bases {
            do {
                guard let url = URL(string: base + path) else {
                    throw CloudError.message("服务地址无效")
                }
                var request = URLRequest(url: url)
                request.httpMethod = method
                request.timeoutInterval = timeout
                request.setValue("application/json", forHTTPHeaderField: "Accept")
                if let token, !token.isEmpty {
                    request.setValue(token, forHTTPHeaderField: "X-Client-Token")
                }
                if let body {
                    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    request.httpBody = try JSONSerialization.data(withJSONObject: body)
                }
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse else {
                    throw CloudError.message("服务端响应异常")
                }
                let root = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
                let code = root.int("code", -1)
                if http.statusCode >= 400 || code != 0 {
                    let message = root.string("msg")
                    throw CloudError.message(message.isEmpty ? "请求失败（HTTP \(http.statusCode)）" : message)
                }
                markPreferred(base)
                return root
            } catch let error as CloudError {
                throw error
            } catch {
                lastError = CloudError.message(Self.describeNetworkError(error))
            }
        }
        throw lastError ?? CloudError.message("网络不可用")
    }
}
