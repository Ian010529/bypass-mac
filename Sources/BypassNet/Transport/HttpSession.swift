import Foundation
import BypassDomain

// MARK: - 12306 端点

public enum EP {
    /// 基础地址。可用环境变量 BYPASS_BASE_URL 覆盖，
    /// 指向本地 mock 服务器做离线端到端测试。
    public static let base: String = {
        if let o = ProcessInfo.processInfo.environment["BYPASS_BASE_URL"], !o.isEmpty {
            return o.hasSuffix("/") ? String(o.dropLast()) : o
        }
        return "https://kyfw.12306.cn"
    }()

    // 初始化 / 会话
    public static let loginInit      = base + "/otn/login/init"
    public static let leftTicketInit = base + "/otn/leftTicket/init"

    /// 全部车站的起售时间（3202 站，638KB JSON）。
    /// 抓包实测：#47 / #1307，GET 无参数，返回 data 数组。
    /// 账号信息（用户名 / 问候语 / 会员等级），POST 空 body
    public static let accountInfo = base + "/otn/index/initMy12306Api"

    public static let saleTime = base + "/otn/index12306/queryAllCacheSaleTime"

    // 扫码登录（统一认证：base 而非 /otn）
    // MARK: 验证码（密码登录）
    /// 取验证码图片。返回 base64 PNG + 点选坐标提示
    // ⚠️ 以下验证码端点 12306 已下线（2026-12 实测 getPassCodeNew 返回"系统忙"）。
    // login/conf 返回 is_login_passCode=N、is_uam_login=Y，现行登录只走扫码。
    // 保留常量仅作历史对照，勿在产品路径使用。
    public static let captchaImage = base + "/passport/captcha/captcha-image64"
    /// 校验点选结果。answer 形如 "112,45,203,88"（每个字的中心点）
    public static let captchaCheck = base + "/passport/captcha/captcha-check"
    /// 账号密码登录
    public static let webLogin     = base + "/passport/web/login"
    /// 是否需要短信核验
    public static let checkUser    = base + "/passport/web/checkUser"

    public static let createQR  = base + "/passport/web/create-qr64"
    public static let checkQR   = base + "/passport/web/checkqr"   // POST

    // 账号密码登录（本地登录）
    public static let loginConf        = base + "/otn/login/conf"
    public static let getPassCode      = base + "/otn/passcodeNew/getPassCodeNew"
    public static let checkRandCode    = base + "/otn/passcodeNew/checkRandCodeAnsyn"
    public static let loginAysnSuggest = base + "/otn/login/loginAysnSuggest"
    public static let loginSlide       = base + "/otn/slide/loginSlide"
    public static let passportUamtk    = base + "/passport/web/auth/uamtk"
    public static let uamtk     = base + "/passport/web/uamtk"
    /// 登录态检查（原版用它判断是否已登录）
    public static let uamtkStatic = base + "/passport/web/auth/uamtk-static"
    public static let uamauth   = base + "/otn/uamauthclient"
    public static let uamauthclient = base + "/otn/uamauthclient"
    public static let logout    = base + "/otn/login/loginOut"

    // 车站数据
    public static let stationJS = base + "/otn/resources/js/framework/station_name.js"

    // 余票查询（服务端会不定期切换 query/queryZ/queryA，逐个回退）
    /// queryG 是当前生效端点（旧端会返回 c_url 指过来），放最前可减少无效请求，
    /// 避免触发风控限流。
    public static let queryPaths = [
        base + "/otn/leftTicket/queryG",
        base + "/otn/leftTicket/queryZ",
        base + "/otn/leftTicket/query"
    ]

    // 乘客（当前版本：confirmPassenger/getPassengerDTOs，传 isTakeParam=false 即不带 token）
    public static let passengerQuery    = base + "/otn/confirmPassenger/getPassengerDTOs"
    public static let passengerQueryOld = base + "/otn/passengers/query"
    /// 未完成订单（抢票前必须检查，否则占座会被拒）
    public static let queryMyOrderNoComplete = base + "/otn/queryOrder/queryMyOrderNoComplete"
    /// 历史订单列表
    public static let queryMyOrder    = base + "/otn/queryOrder/queryMyOrder"
    /// 付款页（HTML，需 REPEAT_SUBMIT_TOKEN）
    public static let payOrderInit    = base + "/otn/payOrder/init"
    /// 出票确认（拿到 orderId 后原版还会调一次）
    public static let resultOrderForDcQueue = base + "/otn/confirmPassenger/resultOrderForDcQueue"

    // 下单
    public static let submitOrderRequest = base + "/otn/leftTicket/submitOrderRequest"
    public static let initDc             = base + "/otn/confirmPassenger/initDc"
    public static let checkOrderInfo     = base + "/otn/confirmPassenger/checkOrderInfo"

    // ── 下单确认相关 ──
    //
    // 【抓包已验证】✅ 原版（Bypass.exe）实际使用的序列：
    //     checkOrderInfo → getQueueCount → confirmSingleForQueue → resultOrderForDcQueue
    //   下面标 ✅ 的几个是在 capture/traffic_all.jsonl 里真实出现过的。
    //
    // 【未经抓包验证】⚠️ 标 warn 的几个只是历史/备用端点，
    //   从未在抓包里出现（出现次数 = 0）。保留它们作为失败时的回退，
    //   但不要把它们当成主路径——出问题时优先怀疑这里。

    /// ✅ 抓包 #2 次：主路径
    public static let getQueueCount      = base + "/otn/confirmPassenger/getQueueCount"
    /// ⚠️ 抓包 0 次：旧版异步端点，仅作回退
    public static let getQueueCountSync  = base + "/otn/confirmPassenger/getQueueCountAsync"
    /// ✅ 抓包 4 次：主路径（排队占座）
    public static let confirmQueue       = base + "/otn/confirmPassenger/confirmSingleForQueue"
    /// ⚠️ 抓包 0 次：Asys 旧端点，仅作回退
    public static let confirmSingleQueue = base + "/otn/confirmPassenger/confirmSingleForQueueAsys"
    /// ⚠️ 抓包 0 次：同步出票端点，仅作回退
    public static let confirmDirect      = base + "/otn/confirmPassenger/confirmSingle"
    public static let confirmSingle      = confirmQueue

    // 票价 / 经停站
    public static let ticketPrice = base + "/otn/leftTicket/queryTicketPrice"
    public static let trainStops  = base + "/otn/czxx/queryByTrainNo"

    // 候补（afterNate/*）
    public static let hbCheckFace      = base + "/otn/afterNate/chechFace"
    public static let hbSubmit         = base + "/otn/afterNate/submitOrderRequest"
    /// ⚠️ 抓包 0 次，未经验证。
    /// 抓包确认的是 querySuccessRate（见下），这个是早期的猜测端点。
    public static let hbSuccessRate    = base + "/otn/afterNate/getSuccessRate"
    public static let hbQueueNum        = base + "/otn/afterNate/getQueueNum"
    public static let hbPassengerInit   = base + "/otn/afterNate/passengerInitApi"
    public static let hbQuerySuccessRate = base + "/otn/afterNate/querySuccessRate"
    public static let hbConfirm         = base + "/otn/afterNate/confirmHB"
    /// 候补订单查询与支付
    public static let hbOrderInit       = base + "/otn/afterNateOrder/init"
    public static let hbOrderQueryQueue = base + "/otn/afterNateOrder/queryQueue"
    /// ⚠️ 抓包 0 次，未经验证。
    /// 抓包只覆盖到 afterNateOrder/queryQueue，没有独立的「未完成候补单」端点。
    public static let hbOrderNoComplete = base + "/otn/afterNateOrder/queryNotComplete"
    public static let hbPayOrderInit    = base + "/otn/afterNatePay/payOrderInit"
    public static let queryOrderWaitTime = base + "/otn/confirmPassenger/queryOrderWaitTime"
    public static let resultOrder        = base + "/otn/confirmPassenger/resultOrderForDcQueue"

    // 时间
    public static let serverTime = base + "/"
}

// MARK: - 代理


// MARK: - 响应

public struct HttpResult {
    public let url: URL
    public let statusCode: Int
    public let data: Data
    public let text: String
    public let json: Any?
    public let headers: [String: String]

    public init(url: URL, statusCode: Int, data: Data, text: String,
                json: Any?, headers: [String: String]) {
        self.url = url
        self.statusCode = statusCode
        self.data = data
        self.text = text
        self.json = json
        self.headers = headers
    }

    /// 大小写不敏感地取响应头。
    /// CFNetwork 的 allHeaderFields 键名大小写不保证（实测有 "Location"
    /// 也有 "location" 两种），直接下标会漏判。
    public func header(_ name: String) -> String? {
        if let v = headers[name] { return v }
        let lower = name.lowercased()
        for (k, v) in headers where k.lowercased() == lower { return v }
        return nil
    }

    public var dict: [String: Any]? { json as? [String: Any] }
    public var ok: Bool { (200..<400).contains(statusCode) }

    /// 12306 风控拦截的强信号（只认这些，避免误判）。
    ///
    /// 曾经把"包含 铁路客户服务中心"当作拦截依据，但那是 12306 正常页面的
    /// 通用标题，正常 HTML 响应（如 init 页）也含它，导致把成功响应误判成
    /// 拦截并触发本冷却，反而阻断了自己。现在只认：
    ///   1) 302 跳 /mormhweb/logFiles/error.html（明确的封禁页）
    ///   2) 空 body 且 3xx（被封时典型表现）
    public var isBlocked: Bool {
        if let loc = header("Location"), loc.contains("error.html") { return true }
        if (300..<400).contains(statusCode) && data.isEmpty { return true }
        return false
    }

    public func str(_ key: String) -> String? {
        guard let v = dict?[key] else { return nil }
        if let s = v as? String { return s }
        if let b = v as? Bool { return b ? "true" : "false" }
        if let n = v as? NSNumber {
            // 注意：JSON 的 true 会被桥接成 NSNumber(1)，直接 stringValue 得到 "1"，
            // 会让 status == "true" 的判断永远失败。这里特判布尔。
            if CFGetTypeID(n) == CFBooleanGetTypeID() {
                return n.boolValue ? "true" : "false"
            }
            return n.stringValue
        }
        return nil
    }

    /// 宽松布尔解析：兼容 true / "true" / 1 / "1" / "Y"
    public func bool(_ key: String) -> Bool? {
        guard let v = dict?[key] else { return nil }
        if let b = v as? Bool { return b }
        if let n = v as? NSNumber { return n.boolValue }
        if let s = v as? String {
            switch s.lowercased() {
            case "true", "1", "y", "yes": return true
            case "false", "0", "n", "no": return false
            default: return nil
            }
        }
        return nil
    }

    public func int(_ key: String) -> Int? {
        if let n = dict?[key] as? NSNumber { return n.intValue }
        if let s = dict?[key] as? String { return Int(s) }
        return nil
    }

    public func obj(_ key: String) -> [String: Any]? { dict?[key] as? [String: Any] }

    /// 宽松解析数值：12306 同一字段可能返回 Int 或字符串（如 result_code 实测为 "0"）
    public func num(_ key: String) -> Int? {
        guard let v = dict?[key] else { return nil }
        if let n = v as? NSNumber { return n.intValue }
        if let s = v as? String { return Int(s) }
        return nil
    }
}

public extension Dictionary where Key == String, Value == Any {
    /// 宽松布尔：兼容 true / "true" / 1 / "1" / "Y" / "N"
    public func looseBool(_ key: String) -> Bool? {
        guard let v = self[key] else { return nil }
        if let b = v as? Bool { return b }
        if let n = v as? NSNumber {
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return n.boolValue }
            return n.intValue != 0
        }
        if let s = v as? String {
            switch s.lowercased() {
            case "true", "1", "y", "yes": return true
            case "false", "0", "n", "no": return false
            default: return nil
            }
        }
        return nil
    }

    public func looseStr(_ key: String) -> String? {
        guard let v = self[key] else { return nil }
        if let s = v as? String { return s }
        if let b = v as? Bool { return b ? "true" : "false" }
        if let n = v as? NSNumber {
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return n.boolValue ? "true" : "false" }
            return n.stringValue
        }
        return nil
    }
}

public extension Error {
    /// 是否是"需要重新登录"类错误
    public var isSessionExpired: Bool {
        if let e = self as? HttpError, case .sessionExpired = e { return true }
        let m = localizedDescription
        return m.contains("会话已过期") || m.contains("请重新登录")
            || m.contains("登录已过期") || m.contains("未登录")
    }
}

/// 阻止 URLSession 自动跟随重定向，保留原始 3xx 状态码。
/// 同时可选放宽 TLS 校验——当用户使用自建代理/抓包代理（HTTPS MITM）时，
/// 服务端证书是由代理临时签发的，严格的证书链校验必然失败。
public final class NoRedirectDelegate: NSObject, URLSessionTaskDelegate {
    /// 是否信任代理签发的证书（仅用户显式开启时）
    public var trustProxyCert = false

    public func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    public func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard trustProxyCert,
              challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust else {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }
}

public enum HttpError: LocalizedError {
    case badURL(String)
    case transport(String)
    case unexpected(String)
    /// 会话失效（12306 用 isRelogin / noLogin 表示）
    case sessionExpired(String)

    public var errorDescription: String? {
        switch self {
        case .badURL(let s): return "地址无效: \(s)"
        case .transport(let s): return "网络错误: \(s)"
        case .unexpected(let s): return s
        case .sessionExpired(let s): return s
        }
    }
}

// MARK: - 会话

/// 独立 HTTP 会话：统一 UA/Referer、Cookie 复用、可选代理、可插拔日志。
public final class HttpSession {
    public static let userAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 "
        + "(KHTML, like Gecko) Chrome/125.0.0.0 Safari/537.36"

    private var session: URLSession!
    /// 不自动跟随重定向的会话：用于需要精确识别 302 封禁跳转的请求
    private var rawSession: URLSession!
    private let redirectDelegate = NoRedirectDelegate()

    /// 公共请求头。必须在每个 URLRequest 上显式设置，
    /// 因为 URLRequest 显式设置的头会覆盖 session 级 httpAdditionalHeaders。
    ///
    /// 关于 Accept-Encoding：早期怀疑「含 gzip 会被 WAF 302」，实测是误判——
    /// 真正的 302 原因是缺少 X-Requested-With。用 gzip 后余票响应从
    /// 41907 字节降到 22884 字节（-45%），查询整体更快。
    /// 原版 Bypass 也是 `gzip, deflate, br, zstd`（见其 BrotliSharpLib/ZstdNet 依赖），
    /// 但 12306 只支持 gzip，br/zstd 会回退。
    public static var defaultHeaders: [String: String] {
        var h: [String: String] = [
            "User-Agent": userAgent,
            "Accept-Encoding": "gzip, deflate"
        ]
        h["Accept"] = "application/json, text/javascript, */*; q=0.01"
        h["Accept-Language"] = "zh-CN,zh;q=0.9"
        h["Origin"] = EP.base
        // 关键：12306 的余票查询等 AJAX 接口会校验这个头。
        // 缺少时 queryG 直接 302 到 mormhweb/logFiles/error.html，
        // 表现和"IP 被封"一模一样，非常容易误判。
        h["X-Requested-With"] = "XMLHttpRequest"
        return h
    }

    /// 统一的请求构造：注入公共头 + 按需覆盖
    private func makeRequest(_ url: URL, method: String,
                             referer: String? = nil,
                             extra: [String: String] = [:]) -> URLRequest {
        var req = URLRequest(url: url)
        req.httpMethod = method
        for (k, v) in Self.defaultHeaders { req.setValue(v, forHTTPHeaderField: k) }
        for (k, v) in extra { req.setValue(v, forHTTPHeaderField: k) }
        req.setValue(referer ?? Self.defaultReferer(url), forHTTPHeaderField: "Referer")
        req.setValue("keep-alive", forHTTPHeaderField: "Connection")
        if ProcessInfo.processInfo.environment["BYPASS_DEBUG_HEADERS"] != nil {
            var dump = "── 发往 \(url.path)?\(url.query ?? "")\n"
            for (k, v) in req.allHTTPHeaderFields ?? [:] { dump += "   \(k): \(v)\n" }
            let jars = HTTPCookieStorage.shared.cookies(for: url) ?? []
            let ck = jars.map { "\($0.name)=\($0.value.prefix(18))" }
            dump += "   [cookie] " + (ck.isEmpty ? "(无)" : ck.joined(separator: "; ")) + "\n"
            FileHandle.standardError.write(Data(dump.utf8))
        }
        return req
    }
    private let lock = NSLock()
    private var _proxy: ProxySetting = .init()

    /// 每完成一次请求回调：(方向, 摘要, 原始报文)
    public var logger: ((LogLevel, String, String?) -> Void)?

    public var proxy: ProxySetting {
        get { lock.lock(); defer { lock.unlock() }; return _proxy }
        set { lock.lock(); _proxy = newValue; lock.unlock(); rebuild() }
    }

    public init() { rebuild() }

    private func rebuild() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 20
        cfg.timeoutIntervalForResource = 40
        cfg.httpShouldSetCookies = true
        cfg.httpCookieStorage = HTTPCookieStorage.shared
        cfg.httpCookieAcceptPolicy = .always
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData

        // 关掉磁盘缓存：CFNetwork 会尝试在 ~/Library/Caches 建 SQLite 缓存库，
        // 在受限环境里写不进去，每次请求都刷一堆 stepSQLStatement 报错。
        // 抢票请求本来就是 no-store，内存缓存也不需要。
        cfg.urlCache = nil
        cfg.httpCookieStorage = HTTPCookieStorage.shared

        // 连接复用是最大的性能杠杆：实测 12306 单次 TLS 握手约 61ms，
        // 而 keep-alive 复用后每个请求只要 17-20ms（提速 77%）。
        // 默认值 6 在多任务并发时会排队，抬高到 8；
        // 同时显式开启 pipe 等待语义，确保同一 host 复用同一条连接。
        cfg.httpMaximumConnectionsPerHost = 8

        cfg.httpAdditionalHeaders = Self.defaultHeaders

        let p = _proxy
        if p.isActive {
            if p.kind == .socks5 {
                var d: [AnyHashable: Any] = [
                    "SOCKSEnable": 1,
                    "SOCKSProxy": p.host,
                    "SOCKSPort": p.port
                ]
                if !p.user.isEmpty { d["SOCKSUser"] = p.user }
                if !p.password.isEmpty { d["SOCKSPassword"] = p.password }
                cfg.connectionProxyDictionary = d
            } else {
                cfg.connectionProxyDictionary = [
                    kCFNetworkProxiesHTTPEnable as String: 1,
                    kCFNetworkProxiesHTTPProxy as String: p.host,
                    kCFNetworkProxiesHTTPPort as String: p.port,
                    kCFNetworkProxiesHTTPSEnable as String: 1,
                    kCFNetworkProxiesHTTPSProxy as String: p.host,
                    kCFNetworkProxiesHTTPSPort as String: p.port
                ]
            }
        }
        session = URLSession(configuration: cfg)

        // 关键：URLSession 默认会跟随 302，把"被封禁跳 error.html"透明变成
        // "200 + error 页面 HTML"，既掩盖了真实状态码，也让日志难以定位。
        redirectDelegate.trustProxyCert = _proxy.trustProxyCert
        rawSession = URLSession(configuration: cfg,
                                delegate: redirectDelegate, delegateQueue: nil)
    }

    public func resetCookies() {
        if let cookies = HTTPCookieStorage.shared.cookies {
            for c in cookies { HTTPCookieStorage.shared.deleteCookie(c) }
        }
        CookieStore.shared.clear()
    }

    public var cookieSummary: String {
        // 12306 的 JSESSIONID 是 Path=/otn，必须按该路径取，否则统计不到
        let u = URL(string: EP.base + "/otn/leftTicket/init")!
        let cs = HTTPCookieStorage.shared.cookies(for: u) ?? []
        return Set(cs.map { "\($0.name)" }).sorted().joined(separator: ",")
    }

    // MARK: 请求

    public func get(_ urlString: String, params: [String: String] = [:], referer: String? = nil) async throws -> HttpResult {
        // 注意：Dictionary 顺序不确定，12306 会校验 query 顺序，必须用有序重载
        try await getOrdered(urlString, params: params.map { ($0.key, $0.value) }, referer: referer)
    }

    /// 按给定顺序拼 query —— 12306 的余票查询**校验参数顺序**，乱序直接 302。
    public func getOrdered(_ urlString: String, params: [(String, String)],
                    referer: String? = nil) async throws -> HttpResult {
        var urlS = urlString
        if !params.isEmpty {
            let q = params.map { "\(Self.pct($0.0))=\(Self.pct($0.1))" }.joined(separator: "&")
            urlS += (urlS.contains("?") ? "&" : "?") + q
        }
        guard let url = URL(string: urlS) else { throw HttpError.badURL(urlS) }
        let req = makeRequest(url, method: "GET", referer: referer)
        return try await perform(req)
    }

    /// 百分号编码：保留 12306 期望的未编码字符（字母数字与 -._~ 及 JSON 里的常见符号）
    public static func pct(_ s: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    public func head(_ urlString: String) async throws -> HttpResult {
        guard let url = URL(string: urlString) else { throw HttpError.badURL(urlString) }
        let req = makeRequest(url, method: "HEAD", referer: EP.base + "/otn/leftTicket/init")
        return try await perform(req)
    }

    /// 有序表单 POST：12306 对部分接口（如订单查询）校验参数顺序
    public func postFormOrdered(_ urlString: String, _ params: [(String, String)],
                         referer: String? = nil) async throws -> HttpResult {
        guard let url = URL(string: urlString) else { throw HttpError.badURL(urlString) }
        var req = makeRequest(url, method: "POST", referer: referer)
        req.setValue("application/x-www-form-urlencoded; charset=UTF-8",
                     forHTTPHeaderField: "Content-Type")
        let body = params.map { "\(Self.pct($0.0))=\(Self.pct($0.1))" }.joined(separator: "&")
        req.httpBody = body.data(using: .utf8)
        return try await perform(req)
    }

    public func postForm(_ urlString: String, _ fields: [String: String], referer: String? = nil) async throws -> HttpResult {
        guard let url = URL(string: urlString) else { throw HttpError.badURL(urlString) }
        var req = makeRequest(url, method: "POST", referer: referer, extra: [
            "Content-Type": "application/x-www-form-urlencoded; charset=UTF-8",
            "X-Requested-With": "XMLHttpRequest"
        ])
        req.httpBody = Self.formEncode(fields).data(using: .utf8)
        return try await perform(req)
    }

    private static func defaultReferer(_ url: URL) -> String {
        if url.path.contains("passport") { return EP.base + "/otn/login/init" }
        return EP.base + "/otn/leftTicket/init"
    }

    private static func formEncode(_ f: [String: String]) -> String {
        f.map { k, v in
            let ek = k.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? k
            let ev = v.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? v
            return "\(ek)=\(ev)"
        }.joined(separator: "&")
    }

    /// 全局最小请求间隔，避免高频请求触发 WAF。
    ///
    /// 实测数据（本机 → 12306）：
    ///   · TCP 建连 1ms，TLS 握手 61ms，HTTP 往返 18ms
    ///   · 连接复用后单次查询 20-22ms（比新建连接快 77%）
    ///   · 原版 Bypass 抓包中同一接口的最小间隔是 252ms
    ///
    /// 因此 0.25 是「与原版一致」的安全默认值；
    /// 开启高速模式可降到 0.10（约 8 次/秒，是原版的 2 倍）。
    private var lastRequestAt: Date = .distantPast
    /// 串行化「算等待 + 占位」，避免并发请求同时通过闸门造成突发
    private let throttleLock = NSLock()
    public var minInterval: TimeInterval = 0.02

    /// 触发风控后的全局冷却截止时间。
    /// 注意：这是进程内状态，重启即清零——服务端封禁是否解除只能靠实际请求判断。
    private(set) var blockedUntil: Date?
    private var blockedCount = 0

    /// 手动清除本地冷却（例如确认服务端已恢复时）
    public func clearCooldown() {
        blockedUntil = nil
        blockedCount = 0
    }

    /// 只读判断：不在 getter 里改状态（原实现会顺手清空，导致并发下状态抖动）
    public var isBlocked: Bool {
        guard let t = blockedUntil else { return false }
        return Date() < t
    }

    public var blockedRemaining: Int {
        guard let t = blockedUntil else { return 0 }
        return max(0, Int(t.timeIntervalSinceNow.rounded(.up)))
    }

    /// 请求节流。
    ///
    /// 并发安全：多个任务同时轮询时，若各自读 lastRequestAt 再 sleep，
    /// 会一起通过闸门形成突发，这正是触发 12306 WAF 的典型形态。
    /// 这里在锁内**预先占位**下一个可用时刻，再在锁外 sleep，
    /// 保证任意两次请求之间至少相隔 minInterval。
    private func throttle() async {
        // 冷却期内先等冷却结束（避免被封时还持续打）
        if let until = blockedUntil, Date() < until {
            let wait = until.timeIntervalSinceNow
            if wait > 0 {
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            }
        }

        throttleLock.lock()
        let now = Date()
        let slot = max(now, lastRequestAt.addingTimeInterval(minInterval))
        lastRequestAt = slot
        throttleLock.unlock()

        let wait = slot.timeIntervalSinceNow
        if wait > 0 {
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
        }
    }

    private func perform(_ req: URLRequest) async throws -> HttpResult {
        // 注意：这里不再因为本地记录过拦截就拒绝发起请求。
        // 之前的做法会在一次误判后把整个 App 锁死（连扫码都做不了），
        // 现在只做日志提示，让用户自己决定是否继续。
        await throttle()
        var lastError: Error?
        for attempt in 0..<3 {
            do {
                let (data, resp) = try await rawSession.data(for: req)
                let http = resp as! HTTPURLResponse
                let text = String(data: data, encoding: .utf8)
                    ?? String(data: data, encoding: .utf8)
                    ?? ""
                let json = try? JSONSerialization.jsonObject(with: data)
                var hdrs: [String: String] = [:]
                for (k, v) in http.allHeaderFields {
                    if let ks = k as? String, let vs = v as? String { hdrs[ks] = vs }
                }
                let result = HttpResult(url: req.url!, statusCode: http.statusCode,
                                        data: data, text: text, json: json, headers: hdrs)
                if result.isBlocked {
                    blockedCount += 1
                    // 连续被拦截才进入冷却：单次偶发多半是端点变更或脏 cookie，
                    // 立刻冷却会把正常流程也卡住。
                    // 退避 5s / 10s / 20s / 40s，上限 60s。
                    if blockedCount >= 3 {
                        let wait = min(60.0, 5.0 * pow(2.0, Double(blockedCount - 3)))
                        blockedUntil = Date().addingTimeInterval(wait)
                        logger?(.warn, "连续 \(blockedCount) 次被拦截，冷却 \(Int(wait))s", nil)
                    } else {
                        logger?(.warn, "该请求被 12306 拦截（返回错误页）", nil)
                    }
                } else if result.ok {
                    // 成功响应说明服务端已放行，清掉本地冷却
                    blockedCount = 0
                    blockedUntil = nil
                }
                if result.isBlocked {
                    logger?(.warn, "   → 状态码 \(http.statusCode)，Location=\(result.header("Location") ?? "-")", nil)
                }
                let shownPath = req.url!.path.isEmpty ? "/" : req.url!.path
                logger?(.net, "\(req.httpMethod ?? "GET") \(shownPath) → \(http.statusCode)",
                        "\(req.url!.absoluteString)\n\n\(text.prefix(4000))")
                return result
            } catch {
                lastError = error
                if attempt < 2 { try? await Task.sleep(nanoseconds: 400_000_000) }
            }
        }
        let msg = lastError?.localizedDescription ?? "未知"
        logger?(.error, "请求失败 \(req.url!.absoluteString.prefix(80))", msg)
        throw HttpError.transport(msg)
    }
}
