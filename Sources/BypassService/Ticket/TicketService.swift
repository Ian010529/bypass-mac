import Foundation
import BypassNet
import BypassDomain

/// 余票解析。
///
/// 字段布局经真实 12306 响应（53 趟车）校验：
///   每行 "|" 分隔，59 个字段；席位取值在 20..32。
///
/// 用 `data.result` 每行的 [34] 字段做交叉校验——它形如 "90M0O0W0"，
/// 偶数位是席别代码，可用来确认某列是否该出现，以及区分动卧与普通软卧。
public final class TicketService {
    private let http: HttpSession
    public var logger: ((LogLevel, String, String?) -> Void)?

    /// 服务端配置。设置后优先使用它下发的 queryUrl，
    /// 让端点迁移能被自动跟上（否则调图后会「查不到任何车次」）。
    public var serverConfig: ServerConfigService?

    private var sessionReady = false

    public init(http: HttpSession) { self.http = http }

    /// 12306 在没有有效会话时会返回 c_url 让客户端绕圈，
    /// 所以首次查询前先访问一次 init 页拿 JSESSIONID。
    private func ensureSession() async {
        guard !sessionReady else { return }
        let hasJSESSION = (HTTPCookieStorage.shared.cookies ?? []).contains { $0.name == "JSESSIONID" }
        if !hasJSESSION {
            _ = try? await http.get(EP.leftTicketInit)
            logger?(.info, "已建立查询会话", nil)
        }
        sessionReady = true
    }
    /// 列下标 -> 席别（已校验）
    private static let seatColumns: [(index: Int, code: String)] = [
        (20, "D"),   // 优选一等座
        (23, "4"),   // 软卧 / 动卧
        (26, "W"),   // 无座
        (28, "3"),   // 硬卧
        (29, "1"),   // 硬座
        (30, "O"),   // 二等座
        (31, "M"),   // 一等座
        (32, "9"),   // 商务座
    ]

    // MARK: 查询

    #if DEBUG
    /// 诊断用：发一次与 query 完全相同的请求，返回原始响应与解析后的行。
    /// 只给审计工具调用，产品路径不走这里。
    public struct RawProbe {
        public var status: Int
        public var rows: [[String]]
        public var map: [String: String]
        public var text: String

        public init(status: Int, rows: [[String]],
                    map: [String: String], text: String) {
            self.status = status
            self.rows = rows
            self.map = map
            self.text = text
        }
    }

    public func queryRaw(_ cond: QueryCondition) async throws -> RawProbe {
        guard let from = cond.fromStation, let to = cond.toStation else {
            throw HttpError.unexpected("缺少车站")
        }
        let params: [(String, String)] = [
            ("leftTicketDTO.train_date", cond.dateString),
            ("leftTicketDTO.from_station", from.telecode),
            ("leftTicketDTO.to_station", to.telecode),
            ("purpose_codes", cond.purposeCode)
        ]
        await ensureSession()
        Self.syncSaveCookies(cond: cond)

        for path in EP.queryPaths {
            let res = try await http.getOrdered(path, params: params)
            guard let obj = res.dict,
                  let d = obj["data"] as? [String: Any],
                  let result = d["result"] as? [String] else { continue }
            let map = (d["map"] as? [String: String]) ?? [:]
            return RawProbe(
                status: res.statusCode,
                rows: result.map { $0.components(separatedBy: "|") },
                map: map,
                text: res.text)
        }
        throw HttpError.unexpected("所有查询端点均失败")
    }
    #endif


    public func query(_ cond: QueryCondition) async throws -> [TrainResult] {
        guard let from = cond.fromStation, let to = cond.toStation else {
            throw HttpError.unexpected("请先选择出发站和到达站")
        }

        // 顺序必须与浏览器一致：train_date → from_station → to_station → purpose_codes
        // 抓包实测：顺序不对会被 302 到 mormhweb/logFiles/error.html
        let params: [(String, String)] = [
            ("leftTicketDTO.train_date", cond.dateString),
            ("leftTicketDTO.from_station", from.telecode),
            ("leftTicketDTO.to_station", to.telecode),
            ("purpose_codes", cond.purposeCode)
        ]

        await ensureSession()

        // 原版查询前会把当前条件写入 _jc_save_* cookie，12306 用它做上下文校验
        Self.syncSaveCookies(cond: cond)

        // 端点顺序：服务端配置下发的 queryUrl 排最前。
        // 这样一旦 12306 把 queryG 换成别的，第一次尝试就打在新端点上，
        // 而不是先在旧端点浪费一次请求。
        serverConfig?.noteQuery()
        var paths = EP.queryPaths
        if let authoritative = serverConfig?.effectiveQueryPath,
           !authoritative.isEmpty {
            paths.removeAll { $0 == authoritative }
            paths.insert(authoritative, at: 0)
        }

        var lastError: Error?
        var blocked = false
        for path in paths {
            do {
                let res = try await http.getOrdered(path, params: params)

                // 服务端可能用 c_url 指示新的端点（如 leftTicket/queryG），跟随一次
                if let cUrl = res.str("c_url"), res.bool("status") == false {
                    // c_url 是相对 /otn/ 的路径，如 "leftTicket/queryG"
                    let rel = cUrl.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                    let fixed = rel.hasPrefix("otn/") ? EP.base + "/" + rel : EP.base + "/otn/" + rel
                    logger?(.info, "端点已迁移，跟随 c_url → /\(rel)", nil)
                    let res2 = try await http.getOrdered(fixed, params: params)
                    if let list = Self.parse(res2) {
                        // 用 .net 级别：高频轮询下每轮都写会刷爆日志
                        // （实测 20ms 时 50 条/秒）。.net 走同一个节流器，
                        // 低频（用户手动查询）照常可见。
                        logger?(.net, "查询到 \(list.count) 趟（\(from.name)→\(to.name) \(cond.dateString)）", nil)
                        return list
                    }
                    logger?(.warn, "c_url 跟随仍失败", String(res2.text.prefix(300)))
                    lastError = HttpError.unexpected("c_url 跟随失败")
                    continue
                }

                if let list = Self.parse(res) {
                    // 同上：.net 以受节流
                    logger?(.net, "查询到 \(list.count) 趟（\(from.name)→\(to.name) \(cond.dateString)）", nil)
                    return list
                }
                if Self.isBlockedPage(res) {
                    if !blocked {
                        blocked = true
                        logger?(.warn, "触发风控拦截（返回门户首页），退避 5s 后重试", nil)
                        try? await Task.sleep(nanoseconds: 5_000_000_000)
                        do {
                            let retry = try await http.getOrdered(path, params: params)
                            if let list = Self.parse(retry) { return list }
                        } catch { /* 继续走其它端点 */ }
                    }
                    lastError = HttpError.unexpected("被风控拦截，请降低查询频率或稍后再试")
                    continue
                }
                logger?(.warn, "解析失败 \(path.suffix(12)) http=\(res.statusCode) len=\(res.data.count)",
                        String(res.text.prefix(200)))
                lastError = HttpError.unexpected("/\(path.split(separator: "/").last ?? "") 无可用数据")
            } catch {
                lastError = error
            }
        }
        throw lastError ?? HttpError.unexpected("余票查询失败")
    }

    // MARK: 解析

    /// 同步 _jc_save_* cookie（原版行为，缺失时查询可能被拒）
    public static func syncSaveCookies(cond: QueryCondition) {
        guard let from = cond.fromStation, let to = cond.toStation else { return }
        func enc(_ name: String, _ code: String) -> String {
            // 站名用 %uXXXX 形式，与原版一致
            name.unicodeScalars.map { String(format: "%%u%04x", $0.value) }.joined()
                + "%2C" + code
        }
        let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd"
        let pairs: [(String, String)] = [
            ("_jc_save_fromStation", enc(from.name, from.telecode)),
            ("_jc_save_toStation", enc(to.name, to.telecode)),
            ("_jc_save_fromDate", cond.dateString),
            ("_jc_save_toDate", df.string(from: Date())),
            ("_jc_save_wfdc_flag", "dc"),
        ]
        for (k, v) in pairs {
            LoginService.setCookie(name: k, value: v, domain: "kyfw.12306.cn", path: "/otn")
        }
    }

    public static func parse(_ res: HttpResult) -> [TrainResult]? {
        guard let root = res.dict else { return nil }
        guard let data = root["data"] as? [String: Any] else { return nil }
        guard let rows = data["result"] as? [String] else { return nil }
        let nameMap = (data["map"] as? [String: String]) ?? [:]

        var out: [TrainResult] = []
        out.reserveCapacity(rows.count)

        for row in rows {
            let f = row.components(separatedBy: "|")
            guard f.count > 35 else { continue }
            guard let code = nonEmpty(f, 3), let startTime = nonEmpty(f, 8) else { continue }

            // [34] 的偶数位 = 该车次存在的席别代码
            let typeLetters = Set(f[34].enumerated().compactMap { i, ch in
                i % 2 == 0 ? ch : nil
            })
            let isDongwo = typeLetters.contains("J") || typeLetters.contains("I")

            var seats: [SeatAvailability] = []
            for col in seatColumns {
                guard col.index < f.count else { continue }
                let raw = f[col.index].trimmingCharacters(in: .whitespaces)
                guard !raw.isEmpty else { continue }

                var type: SeatType
                switch col.code {
                case "D": type = .yxyd
                // 动卧列车（[34] 含 J/I）的 23/28 列分别是软卧与动卧，没有硬卧；
                // 非动卧车才是 23=软卧、28=硬卧。
                case "4": type = .rw
                case "W": type = .wz
                case "3": type = isDongwo && !typeLetters.contains("3") ? .srrb : .yw
                case "1": type = .yz
                case "O": type = .ze
                case "M": type = .zy
                case "9": type = .swz
                default:  continue
                }
                if seats.contains(where: { $0.type == type }) { continue }
                seats.append(SeatAvailability(type: type, text: raw))
            }

            let fromTele = f[6], toTele = f[7]
            out.append(TrainResult(
                secretStr: f[0],
                trainCode: code,
                trainNo: f[2],
                fromTelecode: fromTele,
                toTelecode: toTele,
                fromStation: nameMap[fromTele] ?? fromTele,
                toStation: nameMap[toTele] ?? toTele,
                startTime: startTime,
                arriveTime: nonEmpty(f, 9) ?? "--:--",
                duration: nonEmpty(f, 10) ?? "--:--",
                canWebBuy: nonEmpty(f, 11) ?? "N",
                trainDate: nonEmpty(f, 13) ?? "",
                fromStationNo: nonEmpty(f, 16) ?? "",
                toStationNo: nonEmpty(f, 17) ?? "",
                trainLocation: nonEmpty(f, 15) ?? "",
                useTime: nonEmpty(f, 10) ?? "",
                seats: seats,
                seatDiscountInfo: nonEmpty(f, 39) ?? ""
            ))
        }
        return out
    }

    /// 判断是否被风控拦截。
    ///
    /// 统一委托给 HttpResult.isBlocked（只认 302→error.html 与 3xx+空body）。
    /// 这里额外补一条：本应是 JSON 却返回了 HTML 页面——这说明请求被改写，
    /// 但不能据此断定封禁（可能是端点变更），只作为"该端点不可用"处理。
    public static func isBlockedPage(_ res: HttpResult) -> Bool {
        if res.isBlocked { return true }
        // 期望 JSON 却拿到 HTML，且不是我们认识的 JSON 结构
        let looksHTML = res.text.hasPrefix("<!DOCTYPE") || res.text.hasPrefix("<html")
            || res.text.hasPrefix("\n<!DOCTYPE")
        return looksHTML && res.dict == nil
    }

    private static func nonEmpty(_ f: [String], _ i: Int) -> String? {
        guard i < f.count else { return nil }
        let v = f[i].trimmingCharacters(in: .whitespacesAndNewlines)
        return v.isEmpty ? nil : v
    }

    // MARK: 本地筛选

    /// 结果里的车站名是否落在用户所选站的范围内。
    /// - 精确模式：必须同名
    /// - 同城模式：同城市即可（靠 station_name.js 的城市字段）
    public static func stationInScope(_ actual: String, _ want: Station,
                                      _ c: QueryCondition) -> Bool {
        if actual == want.name { return true }
        guard c.includeSameCityStations else { return false }
        guard !want.isCityAnchor || want.isCityAnchor else { return false }
        // 查表得到实际站的城市
        guard let s = StationStore.shared.station(name: actual) else {
            // 查不到就不敢放行，避免误判
            return false
        }
        return s.city == want.city && !want.city.isEmpty
    }

    /// 车次是否落在任务允许的站点范围内。
    ///
    /// 优先用建任务时锁定的实际站名（pinnedFrom/pinnedTo），
    /// 没有锁定才退回城市级判定。
    public static func trainInScope(_ tr: TrainResult, _ task: GrabTask) -> Bool {
        if let want = task.pinnedFrom {
            if tr.fromStation != want { return false }
        } else if let want = task.condition.fromStation,
                  !stationInScope(tr.fromStation, want, task.condition) {
            return false
        }
        if let want = task.pinnedTo {
            if tr.toStation != want { return false }
        } else if let want = task.condition.toStation,
                  !stationInScope(tr.toStation, want, task.condition) {
            return false
        }
        return true
    }

    public static func filter(_ trains: [TrainResult], by c: QueryCondition) -> [TrainResult] {
        trains.filter { t in
            // 出发站与终到站都要精确匹配。
            //
            // 12306 会把「邻近站」一并返回：查汕尾→广州南，178 行里
            // 只有 113 趟真的从汕尾发车，其余 65 趟分别从陆丰/陆丰东/
            // 陆丰南/鲘门出发。只过滤终到站会导致用户明明搜汕尾，
            // 却被下单到陆丰的票。
            // 站点范围：同城 or 精确。
            //
            // 12306 是按城市查询的：北京(BJP)→上海(SHH) 返回 54 行，
            // 其中 46 趟从北京南发车。若按站名精确过滤，只剩 5 趟，
            // 用户会觉得“车次少了一大半”。
            // 用城市归属判定才符合 12306 语义：
            //   北京南(市=北京) 属于「北京」   ✅
            //   陆丰(市=汕尾)   属于「汕尾」   ✅
            //   增城(市=广州)   属于「广州南」 ✅（同为广州市）
            //
            // 注意：结果行自身始终携带**实际**车站名，
            // 建任务时按行精确锁定，所以不会下错站的票。
            if let want = c.fromStation, !Self.stationInScope(t.fromStation, want, c) {
                return false
            }
            if let want = c.toStation, !Self.stationInScope(t.toStation, want, c) {
                return false
            }
            if c.onlyCanBuy && t.canWebBuy != "Y" { return false }
            if !c.trainPrefixes.isEmpty {
                let p = String(t.trainCode.prefix(1)).uppercased()
                if !c.trainPrefixes.contains(p) { return false }
            }
            if !c.departAfter.isEmpty && t.startTime < c.departAfter { return false }
            if !c.departBefore.isEmpty && t.startTime > c.departBefore { return false }
            if !c.arriveAfter.isEmpty && t.arriveTime < c.arriveAfter { return false }
            if !c.arriveBefore.isEmpty && t.arriveTime > c.arriveBefore { return false }
            if c.minDuration > 0 && t.durationMinutes < c.minDuration { return false }
            if c.maxDuration > 0 && t.durationMinutes > c.maxDuration { return false }
            if !c.seatFilter.isEmpty {
                // 席别筛选只看「这趟车有没有该席别」，不看有没有余票。
                //
                // 之前要求 isAvailable，导致勾选「二等座」后，二等座售罄的
                // 车次会被整个过滤掉——用户根本看不到它，也就无法建候补任务。
                // 有没有票是 another 维度：由 onlyCanBuy 与界面上的徽标体现。
                let has = t.seats.contains { c.seatFilter.contains($0.type) }
                if !has { return false }
            }
            return true
        }
    }
}
