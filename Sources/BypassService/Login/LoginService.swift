import Foundation
import BypassNet
import BypassDomain

/// 登录状态
public enum LoginState: Equatable {
    case loggedOut
    case waitingScan           // 已出码，等待扫码
    case scanned               // 已扫码，等待手机确认
    case loggedIn(user: String)
    case failed(String)
}

/// 扫码登录。
/// 说明：12306 的扫码链路分 create-qr64 / checkqr / uamtk / uamauthclient 四段，
/// 其中 checkqr 的 result_code 语义与返回字段在不同时期有差异，这里做了兼容解析。
public final class LoginService {
    private let http: HttpSession
    public var logger: ((LogLevel, String, String?) -> Void)?

    public private(set) var state: LoginState = .loggedOut
    private(set) var qrImageBase64: String?
    public private(set) var qrUUID: String?

    /// 登录后拿到的 token，下单部分需要
    private(set) var uamtk: String = ""
    private(set) var apptk: String = ""

    public init(http: HttpSession) { self.http = http }

    // MARK: 设备指纹

    /// 12306 用 RAIL_DEVICEID / RAIL_EXPIRATION 做设备标识。
    /// 服务端并不要求它来自真实浏览器，随机但稳定的值即可。
    public func ensureDeviceCookies() {
        let storage = HTTPCookieStorage.shared
        let existing = storage.cookies?.first { $0.name == "RAIL_DEVICEID" }
        if existing != nil { return }

        let deviceId = Self.randomDeviceId()
        let expiration = String(Int(Date().addingTimeInterval(30 * 86400).timeIntervalSince1970 * 1000))
        for (name, value) in [
            ("RAIL_DEVICEID", deviceId),
            ("RAIL_EXPIRATION", expiration),
            ("RAIL_OkLJUJ", "gAUqWSSlBGsqAcJlKGYRxuESuJWxuhKRW"),
        ] {
            if let c = HTTPCookie(properties: [
                .domain: ".12306.cn", .path: "/", .name: name, .value: value,
                .secure: "FALSE", .expires: Date().addingTimeInterval(30 * 86400)
            ]) {
                storage.setCookie(c)
            }
        }
    }
    private static func randomDeviceId() -> String {
        let chars = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-")
        var s = ""
        for _ in 0..<5 { s.append(chars.randomElement()!) }
        s.append(String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(32)))
        s.append("_")
        for _ in 0..<4 { s.append(chars.randomElement()!) }
        return s
    }

    // MARK: 初始化会话

    public func initSession() async throws {
        ensureDeviceCookies()
        // 访问 init 页让服务端下发 JSESSIONID / BIGipServerotn 等
        do {
            _ = try await http.get(EP.loginInit)
            _ = try await http.get(EP.leftTicketInit)
        } catch {
            logger?(.warn, "初始化页面失败（可继续，后续请求会重试）", "\(error)")
        }
        logger?(.info, "会话初始化完成", "cookies=\(http.cookieSummary)")
    }

    // MARK: 出码

    /// 生成登录二维码，成功时 qrImageBase64 可直接转 PNG 显示
    public func createQR() async throws -> String {
        if state != .loggedOut && state != .failed("") { }
        let res = try await http.postForm(EP.createQR, ["appid": "otn"],
                                          referer: EP.base + "/otn/resources/login.html")
        guard let dict = res.dict else {
            throw HttpError.unexpected("二维码接口返回非 JSON: \(res.text.prefix(200))")
        }
        let code = res.num("result_code") ?? -1
        guard code == 0 else {
            let msg = (dict["result_message"] as? String) ?? "生成二维码失败"
            state = .failed(msg)
            throw HttpError.unexpected(msg)
        }
        qrImageBase64 = dict["image"] as? String
        qrUUID = dict["uuid"] as? String
        state = .waitingScan
        logger?(.info, "二维码已生成", "uuid=\(qrUUID ?? "-")")
        return qrImageBase64 ?? ""
    }

    // MARK: 轮询扫码状态

    /// 轮询一次状态。返回 true 表示流程需要继续轮询。
    /// 轮询扫码状态。
    ///
    /// 对齐官方 login_new_v20260207.js 的 popup_checkQr：
    ///   POST /passport/web/checkqr
    ///   data: RAIL_DEVICEID, RAIL_EXPIRATION, uuid, appid='otn'
    /// 注意是 POST 且显式带设备 cookie（GET 不带会被拒）。
    ///
    /// result_code 语义（官方注释）：
    ///   0 未识别（未扫码）
    ///   1 已识别，暂未授权（扫码后待手机确认）
    ///   2 登录成功（已识别且已授权）
    ///   3 已失效
    ///   5 系统异常
    @discardableResult
    public func pollQR() async throws -> Bool {
        // 已经登录成功就停：否则旧的轮询任务会拿着已消费的 uuid
        // 一直收到 code=0，状态却始终是 .loggedIn，永远停不下来。
        if case .loggedIn = state { return false }
        guard let uuid = qrUUID else { throw HttpError.unexpected("尚未生成二维码") }
        let device = Self.deviceCookieValue("RAIL_DEVICEID")
        let expir = Self.deviceCookieValue("RAIL_EXPIRATION")

        let res = try await http.postForm(EP.checkQR, [
            "RAIL_DEVICEID": device,
            "RAIL_EXPIRATION": expir,
            "uuid": uuid,
            "appid": "otn"
        ], referer: EP.base + "/otn/resources/login.html")

        guard let dict = res.dict else { return true }
        let code = res.num("result_code") ?? -1
        let msg = (dict["result_message"] as? String) ?? ""
        // 全量记录响应，便于定位登录卡点（含 uamtk / apptk 等字段）
        logger?(.net, "checkqr 响应 code=\(code) 完整内容",
                String(res.text.prefix(800)))

        switch code {
        case 0:
            if let tk = dict["uamtk"] as? String, !tk.isEmpty { uamtk = tk }
            return true

        case 1:
            if state != .scanned {
                state = .scanned
                logger?(.info, "已扫码，请在手机上确认登录", nil)
            }
            if let tk = dict["uamtk"] as? String, !tk.isEmpty { uamtk = tk }
            return true

        case 2:
            // ── 抓包实测的原版流程（2026-12-07 抓自 Bypass 1.16.68）──
            //
            //   #121 POST checkqr   uuid=..&appid=otn
            //        → {"result_code":"2","uamtk":"eechCsLs...","result_message":"扫码登录成功"}
            //   #123 POST /passport/web/auth/uamtk   appid=otn
            //        Cookie: uamtk=eechCsLs...        ← 关键：必须先把 uamtk 写成 cookie
            //        → {"result_code":0,"newapptk":"G01xOQ7Y..."}
            //   #124 POST /otn/uamauthclient   tk=G01xOQ7Y...
            //        → {"result_code":0,"username":"张三","apptk":"G01xOQ7Y..."}
            //
            // 关键点：auth/uamtk 是靠 cookie 里的 uamtk 认证的，不是靠请求体。
            let directTk = (dict["uamtk"] as? String) ?? ""
            if !directTk.isEmpty {
                uamtk = directTk
                Self.setCookie(name: "uamtk", value: directTk,
                               domain: ".12306.cn", path: "/")
                logger?(.info, "checkqr 返回 uamtk，已写入 cookie", nil)
            }
            logger?(.info, "手机已确认，开始换取登录凭证", nil)

            try await exchangeToken()
            return false

        case 3:
            state = .failed("二维码已失效，请重新出码")
            logger?(.warn, "二维码已失效", nil)
            return false

        default:
            state = .failed(msg.isEmpty ? "扫码状态异常(\(code))" : msg)
            logger?(.error, "扫码登录失败: \(msg)", res.text.prefix(300).description)
            return false
        }
    }

    /// 读取指定 cookie 的值
    public static func deviceCookieValue(_ name: String) -> String {
        (HTTPCookieStorage.shared.cookies ?? []).first { $0.name == name }?.value ?? ""
    }

    /// 扫码确认后：uamtk -> uamauthclient，拿到会话
    /// 扫码确认后换取登录态。
    ///
    /// 依据官方 login_new_v20260207.js：
    ///   popup_loginCallBack → POST popup_passport_uamtk (/passport/web/auth/uamtk)
    ///     但 dataType:"jsonp" —— jQuery 的 JSONP **强制 GET**（忽略 type:"POST"），
    ///     所以真实请求是 GET ?callback=jQuery...&appid=otn。
    ///   成功后取 data.newapptk || data.apptk → POST /otn/uamauthclient { tk }。
    ///
    /// 另外：checkqr 返回 result_code=2 时，服务端往往已经把登录 cookie 种好了，
    /// 这时直接拿 cookie 里的 tk 去换 uamauthclient 即可，不必再调 uamtk。
    /// 扫码确认后换取登录态 —— 严格照抓包实测的原版顺序。
    private func exchangeToken() async throws {
        // 1) auth/uamtk（cookie 里已有 uamtk 才会返回 newapptk）
        var r = try await http.postForm(EP.passportUamtk, ["appid": "otn"],
                                        referer: EP.base + "/otn/resources/login.html")
        var apptk = r.str("newapptk") ?? r.str("apptk") ?? ""
        logger?(.info, "auth/uamtk → \(r.statusCode) apptk=\(apptk.isEmpty ? "空" : String(apptk.prefix(12)) + "…")",
                String(r.text.prefix(240)))

        // 回退：直接 POST 旧路径
        if apptk.isEmpty {
            r = try await http.postForm(EP.uamtk, ["appid": "otn"],
                                        referer: EP.base + "/otn/resources/login.html")
            apptk = r.str("newapptk") ?? r.str("apptk") ?? ""
        }
        // 回退：cookie 里可能已经有
        if apptk.isEmpty { apptk = Self.cookieValue("uamtk") }

        guard !apptk.isEmpty else {
            let names = Set((HTTPCookieStorage.shared.cookies ?? []).map(\.name))
            logger?(.error, "未取到 apptk（cookies: \(names.sorted().joined(separator: ",")))", nil)
            state = .failed("登录凭证获取失败，请重试")
            throw HttpError.sessionExpired("未获取到 apptk")
        }

        // 2) uamauthclient 换用户信息
        let auth = try await http.postForm(EP.uamauthclient, ["tk": apptk],
                                           referer: EP.base + "/otn/resources/login.html")
        logger?(.info, "uamauthclient → \(auth.statusCode)", String(auth.text.prefix(240)))

        self.apptk = auth.str("apptk") ?? apptk
        let code = auth.num("result_code") ?? -1
        let name = auth.str("username") ?? ""

        if code == 0 && !name.isEmpty {
            state = .loggedIn(user: name)
            CookieStore.shared.save()
            logger?(.info, "登录成功: \(name)（cookie 已保存）", "cookies=\(http.cookieSummary)")
            return
        }

        // result_code 非 0：再看是否已登录
        if await isLoggedIn() {
            state = .loggedIn(user: name.isEmpty ? "已登录" : name)
            CookieStore.shared.save()
            logger?(.info, "登录成功（以 uamtk-static 确认）: \(name)", nil)
            return
        }

        let msg = auth.str("result_message") ?? "登录校验失败(\(code))"
        state = .failed(msg)
        throw HttpError.sessionExpired(msg)
    }

    /// 用 uamtk-static 判断登录态（原版用它，比乘客接口轻量且不暴露乘客数据）
    public func isLoggedIn() async -> Bool {
        do {
            let r = try await http.postForm(EP.uamtkStatic, ["appid": "otn"],
                                            referer: EP.base + "/otn/index/initMy12306Api")
            // 已登录时 result_code 为 0 或返回用户名/newapptk
            if r.num("result_code") == 0 { return true }
            if let u = r.str("username"), !u.isEmpty { return true }
            return false
        } catch {
            return false
        }
    }

    /// 写入一个 cookie
    public static func setCookie(name: String, value: String, domain: String, path: String) {
        guard let c = HTTPCookie(properties: [
            .name: name, .value: value, .domain: domain, .path: path,
            .expires: Date().addingTimeInterval(7 * 86400)
        ]) else { return }
        HTTPCookieStorage.shared.setCookie(c)
    }

    /// 读取 cookie 值
    public static func cookieValue(_ name: String) -> String {
        (HTTPCookieStorage.shared.cookies ?? [])
            .first { $0.name == name }?.value ?? ""
    }


    /// 读取 cookie 中的登录 token（tk / uamtk）
    public static func cookieToken() -> String {
        let cookies = HTTPCookieStorage.shared.cookies ?? []
        for name in ["tk", "uamtk", "RAIL_OkLJUJ"] {
            if name == "RAIL_OkLJUJ" { continue }
            if let c = cookies.first(where: { $0.name == name }),
               let v = c.value.removingPercentEncoding, !v.isEmpty {
                return v
            }
        }
        return ""
    }

    // MARK: 拉乘客

    /// 拉取乘客。
    /// 当前版本接口是 confirmPassenger/getPassengerDTOs（POST 空参，
    /// 前端以 isTakeParam:false 调用，即不附加 REPEAT_SUBMIT_TOKEN）。
    /// 返回结构里的 normal_passengers 是乘车人列表。
    public func fetchPassengers() async throws -> [Passenger] {
        var res = try await http.postForm(EP.passengerQuery, [:],
                                          referer: EP.base + "/otn/confirmPassenger/initDc")

        var rows: [[String: Any]] = []
        if let data = res.obj("data") {
            if data.looseBool("noLogin") == true {
                throw HttpError.sessionExpired("未登录或会话已过期")
            }
            rows = (data["normal_passengers"] as? [[String: Any]]) ?? []
            if rows.isEmpty {
                rows = (data["datas"] as? [[String: Any]]) ?? []
            }
        }
        if rows.isEmpty {
            // 回退旧接口
            res = try await http.postForm(EP.passengerQueryOld,
                                          ["pageIndex": "1", "pageSize": "100"],
                                          referer: EP.base + "/otn/confirmPassenger/initDc")
            if let data = res.obj("data") {
                rows = (data["datas"] as? [[String: Any]]) ?? []
            }
        }
        logger?(.info, "乘客接口返回 \(rows.count) 人", nil)
        return Self.parsePassengers(rows)
    }

    /// 从 JSONP 响应里取出 JSON 主体
    public static func extractToken(fromJSONP text: String) -> String? {
        guard let l = text.firstIndex(of: "("),
              let r = text.lastIndex(of: ")"), l < r else { return nil }
        let body = String(text[text.index(after: l)..<r])
        guard let d = body.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else {
            return nil
        }
        if let t = obj["newapptk"] as? String, !t.isEmpty { return t }
        if let t = obj["uamtk"] as? String, !t.isEmpty { return t }
        return nil
    }

    // MARK: 登出

    public func logout() async {
        _ = try? await http.postForm(EP.logout, [:], referer: EP.base + "/otn/leftTicket/init")
        http.resetCookies()
        qrImageBase64 = nil; qrUUID = nil; uamtk = ""; apptk = ""
        state = .loggedOut
    }

    /// 检查是否已登录。
    /// 注意：JSESSIONID 只是匿名会话标识，每次访问 init 页都会下发，
    /// 不能作为"已登录"的依据；只有 tk / uamtk 才代表通过 uamauthclient 换到了登录态。
    public func hasSession() -> Bool {
        let names = Set((HTTPCookieStorage.shared.cookies ?? []).map(\.name))
        return names.contains("tk") || names.contains("uamtk")
    }

    /// 用已有登录态探测一次，确认会话仍有效（启动时免扫码恢复）。
    /// 探针选用 getPassengerDTOs：未登录时它返回 data.noLogin == "true"，
    /// 比依赖内存里的 uamtk 可靠（重启后 uamtk 已丢失，但 cookie 仍在）。
    /// 会话校验结果。
    ///
    /// 必须区分「服务端说没登录」和「网络/解析出错」：
    /// 前者应把用户踢回登录页，后者应保留登录态并提示重试。
    /// 之前两者都返回 nil，一次网络抖动就会把人登出。
    public enum SessionCheck {
        case valid([Passenger])
        case expired
        case unreachable(String)
    }

    /// 校验会话是否仍有效。
    ///
    /// 顺带把响应里的乘客名单带出来：验证会话与拉乘客是**同一个接口**
    /// （getPassengerDTOs），分两次调等于同一份数据请求两遍。
    /// 返回 nil 表示会话无效。
    public func validateSession(knownUser: String? = nil) async -> [Passenger]? {
        switch await checkSession(knownUser: knownUser) {
        case .valid(let list): return list
        default: return nil
        }
    }

    /// 带三态区分的会话校验（启动流程用它，避免网络抖动导致误登出）
    public func checkSession(knownUser: String? = nil) async -> SessionCheck {
        guard hasSession() else { return .expired }
        do {
            let res = try await http.postForm(EP.passengerQuery, [:],
                                              referer: EP.base + "/otn/confirmPassenger/initDc")
            guard let data = res.obj("data") else {
                // 结构异常：多半是被拦或服务端改版，不当作会话失效
                return .unreachable("响应缺少 data（HTTP \(res.statusCode)）")
            }
            // 服务端明确说未登录 → 会话确实过期
            if data.looseBool("noLogin") == true {
                return .expired
            }
            guard let rows = data["normal_passengers"] as? [[String: Any]] else {
                // 没有 normal_passengers 但也**没有** noLogin：
                // 可能是账号下确实没有乘车人，也可能是结构变化。
                // 保守起见按有效处理（能拿到 data 说明已登录）。
                let name = (data["loginUser"] as? String)
                    ?? (data["user_name"] as? String)
                    ?? knownUser
                    ?? "已登录"
                state = .loggedIn(user: name)
                return .valid([])
            }
            let name = (data["loginUser"] as? String)
                ?? (data["user_name"] as? String)
                ?? knownUser
                ?? "已登录"
            state = .loggedIn(user: name)
            return .valid(Self.parsePassengers(rows))
        } catch {
            return .unreachable(error.localizedDescription)
        }
    }

    /// 拉账号信息（用户名/问候语/会员等级）。
    ///
    /// 抓包 #154：POST /otn/index/initMy12306Api 空 body。
    /// 界面上用真实的 user_regard（如「先生,下午好！」）比只显示
    /// 一个名字更像 12306 本身。
    public func fetchAccountInfo() async -> AccountInfo? {
        do {
            let res = try await http.postForm(EP.accountInfo, [:],
                                              referer: EP.base + "/otn/leftTicket/init")
            guard let d = res.obj("data") else { return nil }
            func str(_ k: String) -> String {
                (d[k] as? String) ?? ""
            }
            let info = AccountInfo(
                userName: str("user_name"),
                regard: str("user_regard"),
                memberLevel: str("member_level"),
                userStatus: str("user_status"),
                country: str("country"),
                idTypeCode: str("id_type_code"),
                supportsQR: str("qr_code_url") == "Y",
                needEdit: d.looseBool("needEdit") ?? false)
            logger?(.info, "账号信息：\(info.userName) 等级\(info.memberLevel)", nil)
            return info
        } catch {
            logger?(.warn, "账号信息获取失败: \(error.localizedDescription)", nil)
            return nil
        }
    }

    /// 把 normal_passengers 的原始行转成 Passenger
    static func parsePassengers(_ rows: [[String: Any]]) -> [Passenger] {
        rows.compactMap { d -> Passenger? in
            func s(_ k: String) -> String { (d[k] as? String) ?? "" }
            let name = s("passenger_name")
            guard !name.isEmpty else { return nil }
            return Passenger(
                code: s("passenger_type").isEmpty ? "1" : s("passenger_type"),
                name: name,
                idTypeCode: s("passenger_id_type_code").isEmpty
                    ? "1" : s("passenger_id_type_code"),
                idNo: s("passenger_id_no"),
                passengerTypeName: s("passenger_type_name").isEmpty
                    ? "成人" : s("passenger_type_name"),
                // 抓包实测：passengerTicketStr 第 7 段用的是 mobile_no（含掩码），
                // phone_no 通常是空的，优先 mobile_no。
                phone: s("mobile_no").isEmpty ? s("phone_no") : s("mobile_no"),
                isSelected: false,
                allEncStr: s("allEncStr"))
        }
    }
}

// MARK: - 账号密码登录（本地登录）

/// 依据官方 `login_new_v20260207.js`：
///   配置      POST /otn/login/conf
///   图形验证码 GET  /otn/passcodeNew/getPassCodeNew?module=login&rand=sjrand
///   校验验证码 POST /otn/passcodeNew/checkRandCodeAnsyn  (randCode, rand)
///   登录      POST /otn/login/loginAysnSuggest          (loginUserDTO.user_name/password, randCode)
///   换登录态  POST /passport/web/auth/uamtk             (appid)
///             POST /otn/uamauthclient                   (tk)
///
/// 若服务端启用滑块（slide），则需 POST /otn/slide/loginSlide，
/// 本项目不自动破解滑块，由界面提示用户改用扫码登录。
