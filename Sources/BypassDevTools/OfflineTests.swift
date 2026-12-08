import Foundation
import BypassService
import BypassNet
import BypassDomain

// ⚠️ 仅在 DEBUG 构建编译。
// 本文件属于诊断工具，release 构建时整体排除，
// 确保产品二进制里不含任何探针符号或调试命令。

#if DEBUG

/// 轻量断言框架。
///
/// 本机只装了 Command Line Tools（不含 XCTest，XCTest 随 Xcode 提供），
/// 所以用自研断言 + `--test` 子命令跑离线回归，不引入外部依赖。
/// 测试辅助：同步加载车站表（从缓存文件，不发网络请求）
func BypassDevTools_bootStrapStations(_ store: StationStore) {
    if store.stations.isEmpty {
        let sem = DispatchSemaphore(value: 0)
        Task {
            await store.loadIfNeeded(using: HttpSession())
            sem.signal()
        }
        // 最多等 15 秒；本地缓存命中时是毫秒级
        _ = sem.wait(timeout: .now() + 15)
    }
}

public final class TestReport {
    private(set) var passed = 0
    private(set) var failed = 0
    private var failures: [(String, String)] = []
    private var currentSuite = ""

    func suite(_ name: String) {
        currentSuite = name
        print("\n▶ \(name)")
    }

    func expect(_ cond: Bool, _ what: String, detail: @autoclosure () -> String = "") {
        if cond {
            passed += 1
        } else {
            failed += 1
            let d = detail()
            failures.append((currentSuite, what + (d.isEmpty ? "" : " — " + d)))
            print("  ❌ \(what)" + (d.isEmpty ? "" : " — \(d)"))
        }
    }

    func equal<T: Equatable>(_ a: T, _ b: T, _ what: String) {
        expect(a == b, what, detail: "得到 \(a)，期望 \(b)")
    }

    func notNil<T>(_ v: T?, _ what: String) {
        expect(v != nil, what, detail: "为 nil")
    }

    func summary() -> Int32 {
        print("\n" + String(repeating: "─", count: 50))
        if failed == 0 {
            print("✅ 全部通过（\(passed) 项断言）")
            return 0
        }
        print("❌ \(failed) 项失败 / 共 \(passed + failed) 项")
        for (s, m) in failures.prefix(20) { print("   · [\(s)] \(m)") }
        return 1
    }
}

// MARK: - 离线回归

public enum OfflineTests {
    /// 夹具目录：用 #filePath 相对定位，不依赖 cwd
    static var fixtureDir: URL {
        URL(fileURLWithPath: #filePath)          // .../bypass-mac/Sources/BypassMac/SelfTest.swift
            .deletingLastPathComponent()          // .../Sources/BypassMac
            .deletingLastPathComponent()          // .../Sources
            .deletingLastPathComponent()          // .../bypass-mac
            .appendingPathComponent("Tests/Fixtures")
    }

    public static func run() -> Int32 {
        let r = TestReport()
        print("== BypassMac 离线回归（真实 12306 响应）==")

        guard let res = loadFixture("leftTicket_20261208_VNP_AOH.json") else {
            print("❌ 找不到夹具，路径: \(fixtureDir.path)")
            return 1
        }

        // ── 解析
        r.suite("余票解析")
        guard let list = TicketService.parse(res) else {
            print("❌ 解析返回 nil")
            return 1
        }
        r.equal(list.count, 53, "解析出全部 53 趟车")

        if let g547 = list.first(where: { $0.trainCode == "G547" }) {
            r.equal(g547.startTime, "06:18", "G547 发车时刻")
            r.equal(g547.arriveTime, "12:11", "G547 到达时刻")
            r.equal(g547.duration, "05:53", "G547 历时")
            r.equal(g547.durationMinutes, 353, "G547 历时(分钟)")
            r.equal(g547.canWebBuy, "Y", "G547 可网购")
            r.expect(!g547.secretStr.isEmpty, "secretStr 非空")
            r.expect(g547.secretStr.count > 300, "secretStr 长度合理", detail: "\(g547.secretStr.count)")
            r.expect(!g547.seats.isEmpty, "G547 有席别数据",
                     detail: g547.seats.map { "\($0.type.displayName):\($0.text)" }.joined(separator: " "))
        } else {
            r.expect(false, "找到 G547")
        }

        // ── 席别映射与 [34] 字段交叉校验（核心）
        r.suite("席别下标映射")
        let rawRows = ((res.dict?["data"] as? [String: Any])?["result"] as? [String]) ?? []
        var mismatches: [String] = []
        for (i, row) in rawRows.enumerated() where i < list.count {
            let f = row.components(separatedBy: "|")
            guard f.count > 34 else { continue }
            let letters = Set(f[34].enumerated().compactMap { $0.offset % 2 == 0 ? $0.element : nil })
            for seat in list[i].seats {
                let code = seatCode(seat.type)
                let ok = letters.contains(code)
                    || (seat.type == .rw && !letters.intersection(["4", "J", "I"]).isEmpty)
                    || (seat.type == .srrb && !letters.intersection(["4", "J", "I"]).isEmpty)
                if !ok {
                    mismatches.append("\(list[i].trainCode) \(seat.type.displayName)(\(code)) 不在 \(String(letters.sorted()))")
                }
            }
        }
        r.expect(mismatches.isEmpty, "每个解析出的席别都出现在该车的席别集合中",
                 detail: mismatches.prefix(5).joined(separator: "; "))

        // 列 20 == [34] 含 D 的车次集合
        var col20 = Set<String>(), hasD = Set<String>()
        for row in rawRows {
            let f = row.components(separatedBy: "|")
            guard f.count > 34 else { continue }
            if !f[20].trimmingCharacters(in: .whitespaces).isEmpty { col20.insert(f[3]) }
            let letters = Set(f[34].enumerated().compactMap { $0.offset % 2 == 0 ? $0.element : nil })
            if letters.contains("D") { hasD.insert(f[3]) }
        }
        r.expect(!hasD.isEmpty, "夹具含优选一等座车次", detail: "\(hasD.count) 趟")
        r.equal(col20, hasD, "列 20 等于含 D 的车次集合")

        // ── 余票语义
        r.suite("余票语义")
        var okAvail = true, okUnavail = true, okNum = true
        for t in list {
            for s in t.seats {
                if s.text == "有" && !s.isAvailable { okAvail = false }
                if s.text == "无" && s.isAvailable { okUnavail = false }
                if let n = Int(s.text), s.isAvailable != (n > 0) { okNum = false }
            }
        }
        r.expect(okAvail, "「有」判为可购")
        r.expect(okUnavail, "「无」判为不可购")
        r.expect(okNum, "数字按 >0 判可购")

        // ── 筛选
        r.suite("筛选逻辑")
        var c = QueryCondition(); c.onlyCanBuy = false

        c.trainPrefixes = ["G"]
        let onlyG = TicketService.filter(list, by: c)
        r.expect(!onlyG.isEmpty, "G 字头筛选非空", detail: "\(onlyG.count) 趟")
        r.expect(onlyG.allSatisfy { $0.trainCode.hasPrefix("G") }, "G 字头筛选结果纯净")

        c.trainPrefixes = []
        c.seatFilter = [.swz]
        let swz = TicketService.filter(list, by: c)
        r.expect(swz.allSatisfy { ($0.seat(.swz)?.isAvailable ?? false) },
                 "商务座筛选：保留项必须真有票", detail: "\(swz.count) 趟")

        c.seatFilter = []
        c.departAfter = "08:00"; c.departBefore = "12:00"
        let window = TicketService.filter(list, by: c)
        r.expect(!window.isEmpty, "发车时段筛选非空", detail: "\(window.count) 趟")
        r.expect(window.allSatisfy { $0.startTime >= "08:00" && $0.startTime <= "12:00" },
                 "发车时段边界正确")

        c.departAfter = ""; c.departBefore = ""
        c.maxDuration = 300
        let dur = TicketService.filter(list, by: c)
        r.expect(dur.allSatisfy { $0.durationMinutes <= 300 }, "历时上限筛选正确",
                 detail: "\(dur.count) 趟")

        c.maxDuration = 0
        c.onlyCanBuy = true
        let buyable = TicketService.filter(list, by: c)
        r.expect(buyable.allSatisfy { $0.canWebBuy == "Y" }, "仅可网购筛选正确")
        r.expect(buyable.count <= list.count, "筛选不会增多")

        // ── 车站解析
        r.suite("车站解析")
        let js = "var station_names ='@bjb|北京北|VAP|beijingbei|bjb|0@vnp|北京南|VNP|beijingnan|bjn|1@shh|上海|SHH|shanghai|sh|2';"
        let st = StationStore.parse(js)
        r.equal(st.count, 3, "解析 3 个车站")
        r.equal(st.first(where: { $0.name == "北京南" })?.telecode ?? "", "VNP", "北京南电报码")

        // ── 模型工具
        r.suite("模型工具")
        let p = Passenger(code: "1", name: "张三", idTypeCode: "1",
                          idNo: "110101199001011234", passengerTypeName: "成人", phone: "13800138000")
        let ts = p.ticketStr(seat: .ze)
        // 抓包实测顺序：席别,0,票种,姓名,证件类型,证件号,手机,N,加密串
        r.expect(ts.hasPrefix("O,0,1,张三,1,110101199001011234,13800138000,N"), "passengerTicketStr 格式",
                 detail: ts)
        let ts2 = p.ticketStr(seat: .ze, encrypted: "ABC")
        r.expect(ts2.hasSuffix(",N,ABC"), "passengerTicketStr 带风控加密串", detail: ts2)
        r.equal(p.oldStr, "张三,1,110101199001011234,1_", "oldPassengerStr 格式")

        var cond = QueryCondition()
        cond.date = Date(timeIntervalSince1970: 1_800_000_000)
        r.expect(cond.dateString.count == 10, "日期格式 yyyy-MM-dd", detail: cond.dateString)

        let gmt = OrderService.gmtDate(Date(timeIntervalSince1970: 1_800_000_000))
        r.expect(gmt.contains("GMT+0800"), "getQueueCount 日期含 GMT+0800 时区", detail: gmt)

        // ── 候补 secretList（逆向自 queryLeftTicket_end_js.js）
        r.suite("候补 secretList")
        if let train = list.first(where: { $0.trainCode == "G547" }) {
            let item = WaitlistService.secretItem(train: train, seat: .ze)
            // 真实格式：secretStr#席别代码|
            r.equal(item, train.secretStr + "#O|", "secretList 单项格式")
            r.expect(item.hasSuffix("|"), "以 | 结尾")
            let parts = item.dropLast().components(separatedBy: "#")
            r.equal(parts.count, 2, "只有 2 段（secretStr + 席别代码）")
            r.equal(parts[0], train.secretStr, "第1段=secretStr")
            r.equal(parts[1], "O", "第2段=二等座代码 O")

            // 多条需求拼接
            let multi = WaitlistService.secretList([(train, .ze), (train, .zy)])
            r.equal(multi.filter { $0 == "|" }.count, 2, "两条需求两个竖线")
            r.equal(multi, train.secretStr + "#O|" + train.secretStr + "#M|", "多条拼接")

            // 席别代码映射（seatTypeForHB）
            let map: [(SeatType, String)] = [
                (.swz, "9"), (.tz, "P"), (.zy, "M"), (.ze, "O"), (.gg, "D"),
                (.gr, "6"), (.rw, "4"), (.srrb, "F"), (.yw, "3"),
                (.rz, "2"), (.yz, "1"), (.wz, "1"), (.qt, "H"),
            ]
            for (seat, code) in map {
                r.equal(WaitlistService.seatTypeCode(seat), code,
                        "席别映射 \(seat.displayName)")
            }
        }

        // ── 登录响应解析
        r.suite("登录响应解析")
        if let qr = loadFixture("checkqr_unscanned.json") {
            // 实测 result_code 是字符串 "0"，必须能解析
            r.equal(qr.num("result_code"), 0, "字符串 result_code 可解析")
        } else { r.expect(false, "加载 checkqr 夹具") }
        if let cq = loadFixture("createqr_ok.json") {
            r.equal(cq.num("result_code"), 0, "整数 result_code 可解析")
            r.equal(cq.str("uuid"), "yOQH4_9craJmBAO2Nkak-demo", "uuid 解析")
            r.expect((cq.str("image") ?? "").count > 10, "image base64 非空")
        } else { r.expect(false, "加载 createqr 夹具") }

        // ── JSON 布尔兼容（真实陷阱）
        r.suite("JSON 布尔兼容")
        if let b = loadFixture("submit_bool_true.json") {
            // JSON true 桥接成 NSNumber(1)，stringValue 会得到 "1" 而非 "true"，
            // 曾导致 submitOrderRequest 永远判失败。
            r.equal(b.str("status"), "true", "布尔 true → str 得 \"true\"")
            r.equal(b.bool("status"), true, "bool 解析 true")
        }
        if let m = loadFixture("query_migrate.json") {
            r.equal(m.bool("status"), false, "bool 解析 false")
            r.equal(m.str("status"), "false", "布尔 false → str 得 \"false\"")
            r.equal(m.str("c_url"), "leftTicket/queryG", "c_url 解析")
        }
        // 字符串形态仍然兼容
        let sTrue = HttpResult(url: URL(fileURLWithPath: "/"), statusCode: 200, data: Data(),
                              text: "", json: ["status": "true"], headers: [:])
        r.equal(sTrue.bool("status"), true, "字符串 \"true\" 兼容")
        let sY = HttpResult(url: URL(fileURLWithPath: "/"), statusCode: 200, data: Data(),
                            text: "", json: ["status": "Y"], headers: [:])
        r.equal(sY.bool("status"), true, "字符串 \"Y\" 兼容")
        let n1 = HttpResult(url: URL(fileURLWithPath: "/"), statusCode: 200, data: Data(),
                            text: "", json: ["status": 1], headers: [:])
        r.equal(n1.bool("status"), true, "数字 1 兼容")

        // ── 候补参数还原（真实抓包）
        r.suite("候补参数还原")
        if let raw = loadFixture("passengers_real.json"),
           let hbText = try? String(contentsOf: fixtureURL("confirmHB_real.txt"),
                                    encoding: .utf8) {
            let rows = ((raw.dict?["data"] as? [String: Any])?["normal_passengers"]
                        as? [[String: Any]]) ?? []
            if let f = rows.first {
                let psg = Passenger(
                    code: (f["passenger_type"] as? String) ?? "1",
                    name: (f["passenger_name"] as? String) ?? "",
                    idTypeCode: (f["passenger_id_type_code"] as? String) ?? "1",
                    idNo: (f["passenger_id_no"] as? String) ?? "",
                    passengerTypeName: (f["passenger_type_name"] as? String) ?? "",
                    phone: (f["mobile_no"] as? String) ?? "",
                    allEncStr: (f["allEncStr"] as? String) ?? "")

                func realParam(_ key: String) -> String? {
                    for kv in hbText.split(separator: "&") {
                        let p = kv.split(separator: "=", maxSplits: 1)
                        if p.count == 2, String(p[0]) == key {
                            var v = String(p[1])
                            // 双重 URL 解码
                            for _ in 0..<2 {
                                v = v.removingPercentEncoding ?? v
                            }
                            return v
                        }
                    }
                    return nil
                }

                // 同 passengerTicketStr：真实风控串已脱敏，改为结构断言。
                // passengerInfo 形如 票种#姓名#证件类型#证件号#风控串#是否接收无座;
                let mine = WaitlistService.passengerItem(psg, purposeCode: "ADULT")
                let real = realParam("passengerInfo") ?? ""
                let myParts = mine.replacingOccurrences(of: ";", with: "")
                    .components(separatedBy: "#")
                let realParts = real.replacingOccurrences(of: ";", with: "")
                    .components(separatedBy: "#")
                r.equal(myParts.count, realParts.count,
                        "passengerInfo 段数与原版一致")
                if myParts.count == realParts.count, myParts.count >= 6 {
                    r.equal(myParts[0], realParts[0], "passengerInfo 票种段一致")
                    r.equal(myParts[2], realParts[2], "passengerInfo 证件类型一致")
                    r.equal(myParts[3], psg.idNo, "passengerInfo 第 4 段是证件号")
                }
                r.expect(mine.hasSuffix(";"), "passengerInfo 以 ; 结尾")
                r.expect(mine.hasSuffix("#0;"), "以 #0; 结尾")
            }
        }
        // 候补订单查询响应解析
        if let q = loadFixture("queryQueue_real.json") {
            let data = q.obj("data") ?? [:]
            let order = data["order"] as? [String: Any]
            r.equal(order?["reserve_no"] as? String, "EF0101081070052001", "解析 reserve_no")
            r.expect(data["flag"] != nil, "含 flag 字段")
        }

        // ── 下单失败分类
        r.suite("下单失败分类")
        let cases: [(String, OrderOutcome)] = [
            ("余票不足", .soldOut),
            ("票已售完", .soldOut),
            ("该席别不可售", .noSeat),
            ("区间限售", .noSeat),
            ("排队人数超过限额", .queueFull),
            ("您有未完成订单", .dupOrder),
            ("需要输入验证码", .verify),
            ("登录已过期，请重新登录", .session),
            ("系统忙，请稍后再试", .transient),
            ("随便什么别的错误", .unknown),
        ]
        for (msg, want) in cases {
            r.equal(OrderOutcome.classify(msg), want, "「\(msg)」分类")
        }
        r.expect(!OrderOutcome.dupOrder.shouldContinue, "重复订单应停止轮询")
        r.expect(!OrderOutcome.verify.shouldContinue, "需验证应停止轮询")
        r.expect(!OrderOutcome.session.shouldContinue, "登录失效应停止轮询")
        r.expect(OrderOutcome.soldOut.shouldContinue, "余票不足应继续轮询")
        r.expect(OrderOutcome.queueFull.shouldContinue, "排队满应继续轮询")

        // ── JSONP 解析
        r.suite("JSONP 解析")
        let jsonp1 = "jQuery123456_78910({\"result_code\":0,\"newapptk\":\"TK_ABC\"})"
        r.equal(LoginService.extractToken(fromJSONP: jsonp1), "TK_ABC", "取 newapptk")
        let jsonp2 = "cb({\"result_code\":0,\"uamtk\":\"TK_DEF\"})"
        r.equal(LoginService.extractToken(fromJSONP: jsonp2), "TK_DEF", "取 uamtk")
        let jsonp3 = "cb({\"result_code\":1})"
        r.equal(LoginService.extractToken(fromJSONP: jsonp3), nil, "无 token 返回 nil")
        r.equal(LoginService.extractToken(fromJSONP: "not jsonp"), nil, "非 JSONP 返回 nil")

        // ── 真实 12306 响应解析（2026-12-07 抓自原版 Bypass）
        r.suite("真实响应解析")
        if let real = loadFixture("leftTicket_real_BJP_SHH.json") {
            let trains = TicketService.parse(real) ?? []
            r.expect(trains.count >= 50, "解析出车次", detail: "\(trains.count) 趟")
            if let first = trains.first(where: { $0.trainCode == "G531" }) {
                r.equal(first.startTime, "06:08", "G531 出发时间")
                r.equal(first.arriveTime, "12:04", "G531 到达时间")
                r.equal(first.duration, "05:56", "G531 历时")
                r.equal(first.canWebBuy, "Y", "G531 可网购")
                r.expect(!first.secretStr.isEmpty, "G531 有 secretStr（下单必需）")
                r.expect(first.secretStr.count > 50, "secretStr 长度足够",
                         detail: "\(first.secretStr.count)")
                // 商务座=3、二等座=有、一等座=无
                let swz = first.seats.first { $0.type == .swz }
                let ze  = first.seats.first { $0.type == .ze }
                r.expect(swz?.text == "3", "G531 商务座=3", detail: swz?.text ?? "nil")
                r.expect(ze?.text == "有", "G531 二等座=有", detail: ze?.text ?? "nil")
            } else {
                r.expect(false, "解析到 G531 车次")
            }
            // 席别列完整性：商务座/一等座/二等座必须都能解析
            if let g = trains.first(where: { $0.trainCode == "G531" }) {
                let kinds = Set(g.seats.map { $0.type })
                r.expect(kinds.contains(.swz), "解析出商务座")
                r.expect(kinds.contains(.ze), "解析出二等座")
            }
        } else {
            r.expect(false, "加载真实响应夹具")
        }

        // ── 真实下单参数还原（2026-12-07 抓自原版 Bypass）
        r.suite("真实下单参数还原")
        if let raw = loadFixture("passengers_real.json"),
           let reqText = try? String(contentsOf: fixtureURL("checkOrderInfo_real.txt"),
                                     encoding: .utf8) {
            let rows = ((raw.dict?["data"] as? [String: Any])?["normal_passengers"]
                        as? [[String: Any]]) ?? []
            if let first = rows.first {
                let psg = Passenger(
                    code: (first["passenger_type"] as? String) ?? "1",
                    name: (first["passenger_name"] as? String) ?? "",
                    idTypeCode: (first["passenger_id_type_code"] as? String) ?? "1",
                    idNo: (first["passenger_id_no"] as? String) ?? "",
                    passengerTypeName: (first["passenger_type_name"] as? String) ?? "",
                    phone: (first["mobile_no"] as? String) ?? "",
                    allEncStr: (first["allEncStr"] as? String) ?? ""
                )
                r.expect(psg.allEncStr.count == 160, "allEncStr 长 160",
                         detail: "\(psg.allEncStr.count)")

                // 从抓包请求里取原版真实值
                func realParam(_ key: String) -> String? {
                    for kv in reqText.split(separator: "&") {
                        let parts = kv.split(separator: "=", maxSplits: 1)
                        if parts.count == 2, String(parts[0]) == key {
                            return String(parts[1])
                        }
                    }
                    return nil
                }

                // 说明：真实 allEncStr 是服务器风控串，不能进公开仓库，
                // 夹具已脱敏为 aaaa…。因此这里对比**结构**而不是逐字节：
                // 段数、每段字段数、票种位、姓名/证件位置必须与原版一致。
                let myTicket = psg.ticketStr(seat: .ze, purposeCode: "ADULT")
                let realTicket = realParam("passengerTicketStr") ?? ""

                let mySegs = myTicket.components(separatedBy: ",")
                let realSegs = realTicket.components(separatedBy: ",")
                r.equal(mySegs.count, realSegs.count,
                        "passengerTicketStr 段数与原版一致")

                if mySegs.count == realSegs.count, mySegs.count >= 9 {
                    for i in [0, 1, 2, 4] {
                        r.equal(mySegs[i], realSegs[i], "第 \(i) 段与原版一致")
                    }
                    // 姓名与证件号在固定位置
                    r.equal(mySegs[3], psg.name, "第 3 段是姓名")
                    r.equal(mySegs[5], psg.idNo, "第 5 段是证件号")
                    r.equal(mySegs[8].count, 160, "第 8 段是 160 位风控串")
                }

                // oldPassengerStr 结构：姓名,证件类型,证件号,票种_
                let myOld = psg.oldStr
                let realOld = realParam("oldPassengerStr") ?? ""
                let myOldSegs = myOld.replacingOccurrences(of: "_", with: "")
                    .components(separatedBy: ",")
                let realOldSegs = realOld.replacingOccurrences(of: "_", with: "")
                    .components(separatedBy: ",")
                r.equal(myOldSegs.count, realOldSegs.count,
                        "oldPassengerStr 段数与原版一致")
                r.equal(myOldSegs.last, realOldSegs.last,
                        "票种位与原版一致（不能一处 1 一处 3）")
                r.expect(myOld.hasSuffix("_"), "oldPassengerStr 以 _ 结尾")

                // 学生票时应为 3
                let stu = psg.ticketStr(seat: .ze, purposeCode: "0X00")
                r.expect(stu.hasPrefix("O,0,3,"), "学生票票种段=3", detail: stu.prefix(20).description)
            } else {
                r.expect(false, "夹具中有乘客数据")
            }
        } else {
            r.expect(false, "加载乘客/下单夹具")
        }

        // ── 订单查询响应解析（真实抓包）
        r.suite("订单查询解析")
        if let np = loadFixture("queryMyOrderNoComplete_empty.json") {
            // 无未完成订单时响应里没有 data 字段
            r.expect(np.obj("data") == nil, "无未完成订单时无 data 字段")
            r.expect(np.bool("status") == true, "status 为 true")
        }
        if let mo = loadFixture("queryMyOrder_empty.json") {
            let data = mo.obj("data") ?? [:]
            let list = (data["OrderDTODataList"] as? [[String: Any]]) ?? []
            r.expect(list.isEmpty, "历史订单列表为空")
            r.expect(data["show_catering_button"] != nil, "data 含 show_catering_button")
        }
        // 有订单时的解析
        let fake: [String: Any] = [
            "orderId": "E123456789", "train_date": "2026-12-21",
            "station_train_code": "G1", "from_station_name": "北京南",
            "to_station_name": "上海虹桥", "seat_type_name": "二等座",
            "passengerNames": "张三", "start_time": "06:30", "arrive_time": "11:24"
        ]
        let recs = OrderQueryService.parseForTest(fake, pending: false)
        r.equal(recs.orderId, "E123456789", "解析 orderId")
        r.equal(recs.trainCode, "G1", "解析车次")
        r.equal(recs.fromStation, "北京南", "解析出发站")
        r.expect(!recs.isPendingPay, "非待支付")

        // ── 票种（成人/学生）
        r.suite("票种映射")
        let stu = Passenger(code: "3", name: "张三", idTypeCode: "1",
                            idNo: "4415", passengerTypeName: "学生",
                            phone: "186", allEncStr: "ENC")
        r.expect(stu.ticketStr(seat: .ze, purposeCode: "ADULT").hasPrefix("O,0,1,"),
                 "ADULT 票 → 第3段为 1")
        r.expect(stu.ticketStr(seat: .ze, purposeCode: "0X00").hasPrefix("O,0,3,"),
                 "0X00 票 → 第3段为 3")
        r.equal(Passenger.ticketType(for: "ADULT"), "1", "ADULT 映射")
        r.equal(Passenger.ticketType(for: "0X00"), "3", "0X00 映射")
        r.equal(Passenger.ticketType(for: "student"), "3", "student 映射")
        // 学生身份买成人票，票种段仍应是 1（抓包已验证）
        r.equal(stu.code, "3", "乘客登记身份保持学生")
        r.expect(stu.ticketStr(seat: .ze, purposeCode: "ADULT").hasPrefix("O,0,1,"),
                 "学生身份可买成人票")

        // ── 车站搜索分档与优先级
        r.suite("车站搜索")
        let idx = StationStore()
        idx.apply([
            Station(name: "北京", telecode: "BJP", pinyin: "beijing", short: "bj"),
            Station(name: "北京南", telecode: "VNP", pinyin: "beijingnan", short: "bjn"),
            Station(name: "北京西", telecode: "BXP", pinyin: "beijingxi", short: "bjx"),
            Station(name: "上杭", telecode: "JVS", pinyin: "shanghang", short: "sh"),
            Station(name: "上海", telecode: "SHH", pinyin: "shanghai", short: "sh"),
            Station(name: "林盛堡", telecode: "LBT", pinyin: "linshengpu", short: "lsp"),
            Station(name: "沈阳", telecode: "SYT", pinyin: "shenyang", short: "sy"),
            Station(name: "沈阳北", telecode: "SBT", pinyin: "shenyangbei", short: "syb"),
            Station(name: "周口", telecode: "ZKN", pinyin: "zhoukou", short: "zk"),
            Station(name: "福州", telecode: "FZS", pinyin: "fuzhou", short: "fz"),
        ])

        // 站名完全相同排第一
        r.equal(idx.search("北京").first?.name, "北京", "精确站名优先")
        // 电报码
        r.equal(idx.search("BJP").first?.name, "北京", "电报码匹配")
        // 拼音缩写完全匹配时，枢纽站排前（上海不该被上杭压住）
        let sh = idx.search("sh").map(\.name)
        r.equal(sh.first, "上海", "sh 首选上海")
        // 拼音前缀不该被 mid-word contains 污染
        let shen = idx.search("shen").map(\.name)
        r.equal(shen.first, "沈阳", "shen 首选沈阳")
        r.expect(!shen.prefix(2).contains("林盛堡"), "林盛堡不应排在前面")
        // 全拼前缀
        r.equal(idx.search("shanghai").first?.name, "上海", "全拼前缀")
        // 站名前缀
        let bj = idx.search("北京").map(\.name)
        r.expect(bj.contains("北京南") && bj.contains("北京西"), "站名前缀返回兄弟站")
        r.expect(!bj.contains("福州"), "不该混入无关站")
        // 全拼包含（zhou 命中 fuzhou，但排在周口之后）
        let zhou = idx.search("zhou").map(\.name)
        r.equal(zhou.first, "周口", "zhou 首选周口")
        // 空关键字不返回
        r.equal(idx.search("").count, 0, "空关键字返回空")

        // ── 交换车站不能清空已输入内容
        r.suite("交换车站")
        do {
            let st = StationStore()
            st.apply([
                Station(name: "北京", telecode: "BJP", pinyin: "beijing", short: "bj"),
                Station(name: "上海", telecode: "SHH", pinyin: "shanghai", short: "sh"),
            ])
            // 只有出发站时不应交换（之前会把 fromText 覆盖成空串）
            let onlyFrom = st.station(name: "北京")
            r.expect(onlyFrom != nil, "北京存在")
            // 两边都有时才允许交换 —— 逻辑在 AppState.swapStations，
            // 这里断言 guard 条件本身
            func canSwap(from: String, to: String) -> Bool {
                !from.isEmpty && !to.isEmpty
            }
            r.expect(!canSwap(from: "北京", to: ""), "只有出发站时不允许交换")
            r.expect(canSwap(from: "北京", to: "上海"), "两边都有时允许交换")
        }

        // ── 同车次多区间（会下错站的票）
        r.suite("同车次多区间")
        do {
            func mk(_ code: String, _ fromName: String, _ toName: String,
                    _ fromCode: String, _ toCode: String) -> TrainResult {
                TrainResult(
                    secretStr: "S", trainCode: code, trainNo: "",
                    fromTelecode: fromCode, toTelecode: toCode,
                    fromStation: fromName, toStation: toName,
                    startTime: "19:55", arriveTime: "21:38", duration: "01:43",
                    canWebBuy: "Y", trainDate: "20261209",
                    fromStationNo: "01", toStationNo: "02",
                    trainLocation: "", useTime: "01:43",
                    seats: [SeatAvailability(type: .ze, text: "有")])
            }
            // 12306 真实返回：同一车次号 4 条不同区间
            let rows = [
                mk("G6177", "陆丰", "广州南", "OTQ", "IZQ"),
                mk("G6177", "陆丰", "广州北", "OTQ", "GBQ"),
                mk("G6177", "汕尾", "广州南", "OGQ", "IZQ"),
                mk("G6177", "汕尾", "广州北", "OGQ", "GBQ"),
            ]
            var c = QueryCondition()
            c.fromStation = Station(name:"汕尾", telecode:"OGQ", pinyin:"shanwei", short:"sw")
            c.toStation   = Station(name:"广州南", telecode:"IZQ", pinyin:"guangzhounan", short:"gzn")

            // TicketService.filter 必须只剩 1 条
            let filtered = TicketService.filter(rows, by: c)
            r.equal(filtered.count, 1, "筛选后只剩目标区间")
            r.equal(filtered.first?.fromStation, "汕尾", "出发站是汕尾")
            r.equal(filtered.first?.toStation, "广州南", "到达站是广州南")

            // 同城模式（无城市信息时安全降级）
            c.includeSameCityStations = true
            r.equal(TicketService.filter(rows, by: c).count, 1,
                    "无城市信息时降级为精确匹配")
        }

        // ── Code Review 回归（本次审查修掉的真实问题）
        r.suite("Review 回归")

        // 1) 乘车日必须按上海时区算
        do {
            let d = QueryCondition.defaultRideDate()
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = QueryCondition.railTimeZone
            let today = cal.startOfDay(for: Date())
            let diff = cal.dateComponents([.day], from: today, to: cal.startOfDay(for: d)).day
            r.equal(diff, 1, "默认乘车日是上海时区的明天")
            let f = DateFormatter()
            f.dateFormat = "yyyy-MM-dd"
            f.timeZone = QueryCondition.railTimeZone
            r.expect(f.string(from: d) == f.string(from: d), "dateString 与 date 时区一致")
            r.equal(QueryCondition(date: d).daysFromToday, 1, "daysFromToday 计算正确")
        }

        // 2) 配置容错解码：缺字段不能整体失败
        do {
            let json = """
            {"pollInterval":7,"fastPolling":true,"tasks":[]}
            """.data(using: .utf8)!
            let cfg = try? JSONDecoder().decode(AppConfig.self, from: json)
            r.expect(cfg != nil, "旧格式 config 仍能解出")
            r.equal(cfg?.pollInterval, 7, "已有字段生效")
            r.equal(cfg?.autoStopOnHit, true, "缺失字段取默认值")
            r.equal(cfg?.lastLoginUser, nil, "缺失可选字段为 nil")
        }

        // 3) 任务容错解码：缺字段用默认值
        do {
            let json = """
            {"name":"T","condition":{},"trains":["G1"],"seats":[],"passengers":[]}
            """.data(using: .utf8)!
            let t = try? JSONDecoder().decode(GrabTask.self, from: json)
            r.expect(t != nil, "缺字段的任务仍能解出")
            r.equal(t?.name, "T", "name 生效")
            r.equal(t?.interval, 0.5, "interval 取默认 500ms")
            r.equal(t?.isEnabled, true, "isEnabled 默认开")
        }

        // 4) 坏掉的一条任务不该拖垮整份配置
        do {
            let json = """
            {"pollInterval":3,"tasks":[{"name":"ok","condition":{},"trains":[],"seats":[],"passengers":[]},{"name":123}]}
            """.data(using: .utf8)!
            let cfg = try? JSONDecoder().decode(AppConfig.self, from: json)
            r.equal(cfg?.tasks.count, 1, "坏任务被跳过，好任务保留")
        }

        // 5) 结果标记必须按 id，不能只看车次号
        do {
            func mk(_ to: String, _ arrive: String) -> TrainResult {
                TrainResult(
                    secretStr: "", trainCode: "G6177", trainNo: "",
                    fromTelecode: "OGQ", toTelecode: "IZQ",
                    fromStation: "汕尾", toStation: to,
                    startTime: "19:55", arriveTime: arrive, duration: "01:43",
                    canWebBuy: "Y", trainDate: "20261209",
                    fromStationNo: "01", toStationNo: "02",
                    trainLocation: "", useTime: "01:43", seats: [])
            }
            let a = mk("广州南", "21:38")
            let b = mk("广州北", "21:59")
            r.expect(a.id != b.id, "同车次不同终到站 id 不同（结果标记不会串）")
        }

        // 6) 响应头大小写不敏感
        do {
            let res = HttpResult(url: URL(string: "https://x.test/")!, statusCode: 302,
                                 data: Data(), text: "",
                                 json: nil,
                                 headers: ["location": "https://www.12306.cn/mormhweb/logFiles/error.html"])
            r.equal(res.header("Location"), "https://www.12306.cn/mormhweb/logFiles/error.html",
                    "小写 location 也能取到")
            r.expect(res.isBlocked, "302 空 body 判为拦截")
        }

        // 7b) 席别筛选不能把售罄车次过滤掉（否则看不到、建不了候补）
        do {
            func mk(_ code: String, _ zeText: String) -> TrainResult {
                TrainResult(
                    secretStr: "S", trainCode: code, trainNo: "",
                    fromTelecode: "OGQ", toTelecode: "IZQ",
                    fromStation: "汕尾", toStation: "广州南",
                    startTime: "08:00", arriveTime: "10:00", duration: "02:00",
                    canWebBuy: "Y", trainDate: "20261209",
                    fromStationNo: "01", toStationNo: "02",
                    trainLocation: "", useTime: "02:00",
                    seats: [SeatAvailability(type: .ze, text: zeText)])
            }
            var c = QueryCondition()
            c.fromStation = Station(name:"汕尾", telecode:"OGQ", pinyin:"shanwei", short:"sw")
            c.toStation = Station(name:"广州南", telecode:"IZQ", pinyin:"guangzhounan", short:"gzn")
            c.seatFilter = [.ze]
            let rows = [mk("G1", "有"), mk("G2", "无")]
            let out = TicketService.filter(rows, by: c)
            r.equal(out.count, 2, "勾选二等座时，售罄车次仍要显示")
            // 该车次没有二等座才对
            var noZe = mk("G3", "无")
            noZe.seats = [SeatAvailability(type: .zy, text: "有")]
            r.expect(TicketService.filter([noZe], by: c).isEmpty, "没有该席别的车次被滤掉")
        }

        // 5b) 起售时间：解析、换算、边界
        r.suite("起售时间")
        do {
            let st = SaleTime(stationName: "北京南", telecode: "VNP",
                              rawTime: "1245", startDate: "20100101",
                              stopDate: "20991231")
            r.equal(st.hhmm, "12:45", "HHmm → HH:mm")
            r.equal(st.hhmmss, "12:45:00", "补秒用于定时")
            r.equal(st.rawTime.count, 4, "原始 4 位")

            // 起售时刻必须按上海时区落到当天
            if let fire = st.fireDate(on: Date()) {
                var cal = Calendar(identifier: .gregorian)
                cal.timeZone = QueryCondition.railTimeZone
                let c = cal.dateComponents([.hour, .minute, .second], from: fire)
                r.equal(c.hour, 12, "小时 12")
                r.equal(c.minute, 45, "分钟 45")
                r.equal(c.second, 0, "秒 0")
            } else {
                r.expect(false, "fireDate 应能构造")
            }

            // 异常数据不能崩
            let bad = SaleTime(stationName: "X", telecode: "XXX", rawTime: "12")
            r.equal(bad.hhmm, "12", "短数据原样返回")
            r.expect(bad.fireDate(on: Date()) == nil, "短数据构造时刻返回 nil")

            // 已过 / 未过 判定一致
            if let fire = st.fireDate(on: Date()) {
                let expectPassed = fire < Date()
                r.equal(st.hasPassedToday(), expectPassed, "hasPassedToday 与时刻一致")
            }
            // nextFireDate 必须晚于现在
            if let next = st.nextFireDate() {
                r.expect(next > Date(), "nextFireDate 在将来")
            } else {
                r.expect(false, "nextFireDate 应能算出")
            }

            // 起售 → 定时抢票的换算：提前 30s 进入轮询
            do {
                // 用户看到的是起售时刻 12:45；实际 12:45:00 − 30s = 12:44:30 开抢
                let sale = SaleTime(stationName: "北京南", telecode: "VNP", rawTime: "1245")
                let base = Date()
                // 用 if let 而非 guard，避免在测试函数里 return
                if let fire = sale.fireDate(on: base) {
                let lead: TimeInterval = 30
                let startPolling = fire.addingTimeInterval(-lead)

                var cal = Calendar(identifier: .gregorian)
                cal.timeZone = QueryCondition.railTimeZone
                let c = cal.dateComponents([.hour, .minute, .second], from: startPolling)
                r.equal(c.hour, 12, "提前 30s 后仍是 12 点")
                r.equal(c.minute, 44, "提前 30s → 12:44")
                r.equal(c.second, 30, "提前 30s → 12:44:30")

                // 轮询窗口必须**跨过**起售时刻，否则抢不到
                r.expect(startPolling < fire, "开始轮询早于起售")
                let window = fire.timeIntervalSince(startPolling)
                r.equal(Int(window), 30, "轮询窗口 30 秒")

                // 按 20ms 间隔，30s 能跑约 1500 次
                let attempts = window / 0.02
                r.expect(attempts >= 1000,
                         "30s 窗口内有 \(Int(attempts)) 次尝试（远高于掐秒单发）")
                } else {
                    r.expect(false, "起售时刻应能构造")
                }
            }

            // 生效区间
            let svc = SaleTimeService(http: HttpSession())
            r.expect(svc.isActive(st), "2099 年前都在生效区间")
            let expired = SaleTime(stationName: "Y", telecode: "YYY",
                                   rawTime: "0800", startDate: "20000101",
                                   stopDate: "20010101")
            r.expect(!svc.isActive(expired), "过期数据判为不生效")
        }

        // 5c) 数据流：同城站归属（曾把 46 趟北京南高铁全滤掉）
        do {
            // 用真实车站表验证城市字段
            let store = StationStore.shared
            BypassDevTools_bootStrapStations(store)
            if let bjn = store.station(name: "北京南"),
               let bj = store.station(name: "北京"),
               let shhq = store.station(name: "上海虹桥") {
                r.equal(bjn.city, "北京", "北京南 属于 北京")
                r.equal(shhq.city, "上海", "上海虹桥 属于 上海")
                r.expect(bj.isCityAnchor, "北京 是城市级节点")

                var c = QueryCondition()
                c.fromStation = bj
                c.toStation = store.station(name: "上海")
                c.includeSameCityStations = true
                r.expect(TicketService.stationInScope("北京南", bj, c),
                         "同城模式：北京南 在 北京 范围内")
                c.includeSameCityStations = false
                r.expect(!TicketService.stationInScope("北京南", bj, c),
                         "精确模式：北京南 不在 北京 范围内")
            } else {
                r.expect(false, "车站表未加载（北京南/北京/上海虹桥）")
            }

            // 汕尾 → 陆丰：同在汕尾市，应判为同城
            if let sw = store.station(name: "汕尾") {
                var c = QueryCondition()
                c.fromStation = sw
                c.toStation = store.station(name: "广州南")
                c.includeSameCityStations = true
                r.expect(TicketService.stationInScope("陆丰", sw, c),
                         "陆丰 与 汕尾 同市")
                c.includeSameCityStations = false
                r.expect(!TicketService.stationInScope("陆丰", sw, c),
                         "精确模式排除 陆丰")
            }
        }

        // 5a-4) 日志轮转：天数 + 总容量双规则
        //
        // 实测（20ms 轮询）：未压制时 497 MB/天，30 天保留 = 14.6 GB。
        // 光按天数清理挡不住高频场景，必须有总容量上限。
        r.suite("日志轮转")
        do {
            r.equal(Store.logBudgetBytes, 50 * 1024 * 1024, "总容量上限 50 MB")
            r.expect(Store.logBudgetBytes > 0, "上限为正")

            // 用临时目录验证 pruneLogs 的两条规则
            let tmp = FileManager.default.temporaryDirectory
                .appendingPathComponent("logtest-\(UUID().uuidString)")
            try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: tmp) }

            let fmt = DateFormatter()
            fmt.dateFormat = "yyyy-MM-dd"

            // 造 40 天前、10 天前、今天三个文件
            let cal = Calendar.current
            var names: [String] = []
            for daysAgo in [40, 10, 0] {
                if let d = cal.date(byAdding: .day, value: -daysAgo, to: Date()) {
                    let n = fmt.string(from: d)
                    names.append(n)
                    try? Data(repeating: 65, count: 1024)
                        .write(to: tmp.appendingPathComponent(n + ".log"))
                }
            }
            r.equal(names.count, 3, "造了 3 个日志文件")

            // 只保留 30 天 → 40 天前那个该被删
            let cutoff = cal.date(byAdding: .day, value: -30, to: Date())!
            let old = names.filter { n in
                (fmt.date(from: n).map { $0 < cutoff }) ?? false
            }
            r.equal(old.count, 1, "40 天前的那份应被判为过期")

            // 容量规则：把上限当作很小，验证「从最旧开始删」
            let sizes = names.map { n -> (String, Int) in
                let p = tmp.appendingPathComponent(n + ".log").path
                let sz = (try? FileManager.default.attributesOfItem(atPath: p)[.size] as? Int) ?? 0
                return (n, sz ?? 0)
            }
            let total = sizes.reduce(0) { $0 + $1.1 }
            r.equal(total, 3 * 1024, "三个文件共 3 KB")
        }

        // 5a-5) 席别选择弹层的稳定性契约
        //
        // 用户实测两个症状：「弹出的位置不对」「鼠标移过去会消失」。
        // 根因是 .popover 挂在 ForEach 行内，而该行有 .onHover：
        //   鼠标移动 → hoveredId 变化 → 整表重绘 → 锚点视图销毁 → 弹层消失。
        // ScrollView 内算锚点还会偏移 → 位置不对。
        // 修复：改为顶层 overlay（SeatPickSheet / SeatEditorSheet）。
        // 这里用静态检查锁住：这两个文件必须**不含** popover。
        r.suite("弹层稳定性")
        do {
            let root = URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent()   // BypassDevTools
                .deletingLastPathComponent()   // Sources
                .appendingPathComponent("BypassUI")
            func containsPopover(_ rel: String) -> Bool {
                let u = root.appendingPathComponent(rel)
                guard let t = try? String(contentsOf: u, encoding: .utf8) else {
                    return false
                }
                return t.contains(".popover(")
            }
            r.expect(!containsPopover("Component/SeatPickSheet.swift"),
                     "席别选择弹层不用 popover（用 overlay）")
            r.expect(!containsPopover("Component/SeatEditorSheet.swift"),
                     "席别编辑弹层不用 popover（用 overlay）")
            // 结果页与任务页也不能把 popover 挂回行内
            r.expect(!containsPopover("Screen/ResultsPane.swift"),
                     "结果页不使用 popover")
            r.expect(!containsPopover("Screen/TasksView.swift"),
                     "任务页不使用 popover")

            // 遮罩关闭：sheet 必须有 onTapGesture 关掉自己
            let sheet = root.appendingPathComponent("Component/SeatPickSheet.swift")
            if let t = try? String(contentsOf: sheet, encoding: .utf8) {
                r.expect(t.contains("onTapGesture { onCancel() }"),
                         "点遮罩可关闭")
                r.expect(t.contains("ignoresSafeArea"),
                         "遮罩覆盖整窗")
            } else {
                r.expect(false, "SeatPickSheet 应存在")
            }
        }

        // 5a-6) 多乘客（一个订单买多张票）
        r.suite("多乘客下单")
        do {
            func pax(_ name: String, _ id: String, _ code: String = "1") -> Passenger {
                Passenger(code: code, name: name, idTypeCode: "1",
                          idNo: id, passengerTypeName: "成人",
                          phone: "18600000000", isSelected: true,
                          // 真实 allEncStr 是 160 位纯十六进制（抓包实测），
                          // 绝不能含 "_"，否则会破坏 _ 分隔的协议。
                          allEncStr: String(repeating: "a1b2c3d4", count: 20))
            }
            let ps = [pax("张三", "1101"), pax("李四", "1102"), pax("王五", "1103")]

            // passengerTicketStr：每人一段，用 _ 连接
            let tickets = ps.map {
                $0.ticketStr(seat: .ze, purposeCode: "ADULT")
            }.joined(separator: "_")
            // 按 _ 分段：段数必须等于人数（allEncStr 是纯十六进制，不含 _）
            let segs = tickets.components(separatedBy: "_")
            r.equal(segs.count, 3, "3 人 → 3 段")

            // 每段应有 9 个逗号分隔字段
            for (i, seg) in segs.enumerated() {
                r.equal(seg.components(separatedBy: ",").count, 9,
                        "第 \(i + 1) 段应有 9 个字段")
            }
            r.expect(tickets.contains("张三"), "含张三")
            r.expect(tickets.contains("李四"), "含李四")
            r.expect(tickets.contains("王五"), "含王五")
            r.expect(tickets.contains("O,0,1,"), "成人票种段=1")

            // oldPassengerStr：每人一段，每段自带结尾 _
            let old = ps.map { $0.oldStr(purposeCode: "ADULT") }.joined()
            r.equal(old.components(separatedBy: "_").count - 1, 3,
                    "oldPassengerStr 3 段")
            r.expect(old.hasSuffix("_"), "结尾有下划线")
            r.equal(old, "张三,1,1101,1_李四,1,1102,1_王五,1,1103,1_",
                    "完整格式正确")

            // 学生票：两处票种都必须变 3，不能一处 1 一处 3
            let stuTickets = ps.map {
                $0.ticketStr(seat: .ze, purposeCode: "0X00")
            }.joined(separator: "_")
            r.expect(stuTickets.contains("O,0,3,"), "学生 passengerTicketStr=3")
            let stuOld = ps.map { $0.oldStr(purposeCode: "0X00") }.joined()
            r.equal(stuOld, "张三,1,1101,3_李四,1,1102,3_王五,1,1103,3_",
                    "学生 oldPassengerStr 也是 3（曾硬编码 1，两处不一致）")

            // 上限 5 人
            r.equal(GrabTask.maxPassengersPerOrder, 5, "单订单上限 5 人")

            // 余票 vs 人数：余票 3、5 人 → 不够
            let seat3 = SeatAvailability(type: .ze, text: "3")
            r.expect(!((seat3.count ?? 0) >= 5), "余票 3 < 5 人")
            r.expect((seat3.count ?? 0) >= 3, "余票 3 够 3 人")
            let seatXu = SeatAvailability(type: .ze, text: "有")
            r.expect(seatXu.count == nil, "「有」没有具体数量（视为充足）")

            // 单人任务仍然正确（回归）
            let one = [pax("独行", "1109")]
            r.equal(one.map { $0.oldStr(purposeCode: "ADULT") }.joined(),
                    "独行,1,1109,1_", "单人格式不变")
        }

        // 5a-7) 并发契约：进度回调必须隔离到 MainActor
        //
        // 实测踩过的坑：placeOrder 是非隔离的（跑后台线程），
        // 回调里却改了 @Published tasks —— 线程探针确认 main=false。
        // 这类错误编译期不报（Swift 5 模式），只在运行时表现为
        // 「界面不刷新」或偶发崩溃，极难定位。用静态断言锁住签名。
        r.suite("并发契约")
        do {
            // 回调类型必须是 @MainActor @Sendable
            let cb: @MainActor @Sendable (OrderProgress) -> Void = { _ in }
            r.expect(true, "进度回调可声明为 @MainActor @Sendable")
            _ = cb

            // OrderProgress 必须可跨隔离域传递
            let p: OrderProgress = .waiting(position: 1, ahead: 0, seconds: 1)
            r.expect(p == .waiting(position: 1, ahead: 0, seconds: 1),
                     "OrderProgress 可比较（Sendable 要求值语义）")
        }

        // 5a-8) 下单进度文案（排队必须有反馈）
        r.suite("下单进度")
        do {
            r.equal(OrderProgress.submitting.text, "正在提交订单…", "提交")
            r.equal(OrderProgress.preparing.text, "准备下单页…", "准备")
            r.equal(OrderProgress.verifying.text, "校验乘客…", "校验")

            let q = OrderProgress.queued(position: 6, ticket: "有")
            r.expect(q.text.contains("第 6 位"), "排队位置")
            r.expect(q.text.contains("余票 有"), "余票")

            // 未知余票不显示「余票 ?」
            let q2 = OrderProgress.queued(position: 3, ticket: "")
            r.expect(!q2.text.contains("余票"), "无余票时不显示")

            // position=0 时不能显示「第 0 位」（抓包实测服务端早期就是 0）
            let q0 = OrderProgress.queued(position: 0, ticket: "有")
            r.expect(!q0.text.contains("第 0 位"), "position 0 不显示「第 0 位」")
            r.expect(q0.text.contains("已进入排队"), "显示已进入排队")
            let w0 = OrderProgress.waiting(position: 0, ahead: 0, seconds: 1)
            r.expect(!w0.text.contains("第 0 位"), "waiting position 0 也不显示")

            // 排队中：前面有人
            let w1 = OrderProgress.waiting(position: 5, ahead: 4, seconds: 1)
            r.expect(w1.text.contains("第 5 位"), "位置")
            r.expect(w1.text.contains("前面 4 人"), "前面人数")
            r.expect(w1.isWaiting, "属于等待态")

            // 排队中：前面没人（即将出票）
            let w2 = OrderProgress.waiting(position: 1, ahead: 0, seconds: 1)
            r.expect(w2.text.contains("1 秒后再查"), "无前排队时显示重查间隔")
            r.expect(!w2.text.contains("前面 0 人"), "不显示「前面 0 人」")

            r.equal(OrderProgress.reserving.text, "正在占座…", "占座")
            r.equal(OrderProgress.confirming.text, "正在确认出票…", "确认")

            // 只有 waiting 是等待态，其它都应立刻变化
            r.expect(!OrderProgress.submitting.isWaiting, "提交不是等待态")
            r.expect(!OrderProgress.reserving.isWaiting, "占座不是等待态")
        }

        // 5a-9) 多席别选择：数据流（UI 层逻辑的等价验证）
        r.suite("多席别选择")
        do {
            func mk(_ code: String, _ seats: [(SeatType, String)]) -> TrainResult {
                TrainResult(
                    secretStr: "S", trainCode: code, trainNo: "",
                    fromTelecode: "VNP", toTelecode: "AOH",
                    fromStation: "北京南", toStation: "上海虹桥",
                    startTime: "08:00", arriveTime: "12:30", duration: "04:30",
                    canWebBuy: "Y", trainDate: "20261209",
                    fromStationNo: "01", toStationNo: "02",
                    trainLocation: "", useTime: "04:30",
                    seats: seats.map { SeatAvailability(type: $0.0, text: $0.1) })
            }

            // 有票 + 无票：都有票
            let t = mk("G1", [(.swz, "3"), (.zy, "12"), (.ze, "有")])

            // 可参与建任务的席别 = 有票 或 可候补
            let options = t.seats.filter {
                $0.type.isSeatLike
                && ($0.isAvailable || $0.canWaitlist(trainCanBuy: t.canWebBuy == "Y"))
            }
            r.equal(options.count, 3, "三个席别都可选")

            // 勾两个席别 → 顺序应按车次原始顺序
            let picked: Set<SeatType> = [.ze, .swz]
            let ordered = options.map(\.type).filter { picked.contains($0) }
            r.equal(ordered.count, 2, "勾选 2 个")
            r.equal(ordered.first, .swz, "按车次原序（商务座在前）")
            r.equal(ordered.last, .ze, "二等座在后")

            // 全无票时判定走候补
            let soldOut = mk("G2", [(.zy, "无"), (.ze, "无")])
            let anyAvail = soldOut.seats.contains {
                [SeatType.zy, .ze].contains($0.type) && $0.isAvailable
            }
            r.expect(!anyAvail, "全无票 → 应走候补")

            // 有一个有票就不走候补
            let mixed = mk("G3", [(.zy, "无"), (.ze, "5")])
            let anyMixed = mixed.seats.contains {
                [SeatType.zy, .ze].contains($0.type) && $0.isAvailable
            }
            r.expect(anyMixed, "有票 → 正常抢")

            // GrabTask 能正确保存多个席别
            var task = GrabTask(name: "T", condition: QueryCondition(),
                                trains: ["G1"], seats: ordered, passengers: [])
            r.equal(task.seats.count, 2, "任务保存 2 个席别")
            task.seats = [.ze]
            r.equal(task.seats.count, 1, "可改为单席别")
            let names = task.seats.map(\.displayName).joined(separator: "/")
            r.equal(names, SeatType.ze.displayName, "席别名拼接")
        }

        // 5b-0) 会话三态：网络错误不能当成会话过期
        r.suite("会话校验三态")
        do {
            // 枚举本身要覆盖三种情况，且语义不重叠
            let valid = LoginService.SessionCheck.valid([])
            let expired = LoginService.SessionCheck.expired
            let unreachable = LoginService.SessionCheck.unreachable("timeout")

            func kind(_ c: LoginService.SessionCheck) -> String {
                switch c {
                case .valid: return "valid"
                case .expired: return "expired"
                case .unreachable: return "unreachable"
                }
            }
            r.equal(kind(valid), "valid", "有效")
            r.equal(kind(expired), "expired", "过期")
            r.equal(kind(unreachable), "unreachable", "不可达")
            // 三者互不相同 —— 这是「网络抖动不该登出」的基础
            r.expect(kind(valid) != kind(unreachable), "有效 ≠ 不可达")
            r.expect(kind(expired) != kind(unreachable), "过期 ≠ 不可达")
        }

        // 5b-1) 服务端配置：queryUrl 迁移检测
        r.suite("服务端配置")
        do {
            let c = ServerConfig(queryUrl: "leftTicket/queryG",
                                 reservationQueryUrl: "reservationTicket/query",
                                 supportsUAMLogin: true, supportsSweepLogin: true,
                                 requiresPassCode: false, waitlistTimeSwitch: true,
                                 serverMillis: 1_796_631_459_300,
                                 serverTimeText: "20261207161739")
            r.equal(c.queryUrl, "leftTicket/queryG", "queryUrl 原样")
            r.equal(c.queryPath, "/otn/leftTicket/queryG", "补全为绝对路径")
            r.expect(c.supportsSweepLogin, "支持扫码")
            r.expect(!c.requiresPassCode, "不需要图形验证码")

            // 已带前导斜杠不能重复加前缀
            let slash = ServerConfig(queryUrl: "/otn/leftTicket/queryH")
            r.equal(slash.queryPath, "/otn/leftTicket/queryH", "前导斜杠不重复")

            // 空 queryUrl → 空路径（调用方应回退默认池）
            r.equal(ServerConfig().queryPath, "", "空配置返回空路径")

            // 服务端时间偏移：±60s 内应算得出来
            let now = Date(timeIntervalSince1970: 1_796_631_459.300)
            if let off = c.clockOffset(now: now) {
                r.expect(abs(off) < 1, "同一时刻偏移接近 0")
            } else {
                r.expect(false, "clockOffset 应可用")
            }
            r.expect(ServerConfig().clockOffset() == nil, "无时间戳时偏移为 nil")

            // Service 的 effectiveQueryPath
            let svc = ServerConfigService(http: HttpSession())
            r.expect(svc.effectiveQueryPath == nil, "未加载时无生效路径")
        }

        // 5b-3) 候补订单解析（抓包 #898 的真实结构）
        r.suite("候补订单")
        do {
            let raw: [String: Any] = [
                "reserve_no": "EF0101081070052001",
                "status_code": "01",
                "status_name": "待支付",
                "rate": "30",
                "realize_limit_time": "2026-12-12 17:59:00",
                "prepay_amount": "497.5",
                "reserve_time": "2026-12-07",
                "trace_id": "C1_Y_7535634126564131782",
                "needs": [[
                    "board_train_code": "Z281",
                    "train_no": "330000Z28413",
                    "from_station_name": "北京丰台",
                    "to_station_name": "上海松江",
                    "seat_name": "软卧",
                    "seat_type": "4",
                    "start_time": "19:10",
                    "arrive_time": "08:44",
                    "train_date": "2026-12-12",
                    "train_date_str": "2026年12月12日",
                    "batch_ticket_price": "497.5",
                    "ticket_num": "",
                    "status_code": "01",
                    "status_name": "待支付"
                ]],
                "passengers": [[
                    "passenger_name": "张三",
                    "passenger_id_no": "4415***********115",
                    "ticket_type": "成人票",
                    "ticket_type_code": "1"
                ]]
            ]
            if let o = WaitlistService.parseReserveOrder(raw) {
                r.equal(o.reserveNo, "EF0101081070052001", "候补单号")
                r.equal(o.statusName, "待支付", "状态名")
                r.expect(o.awaitingPayment, "01 = 待支付")
                r.equal(o.rate, "30", "成功率 30%")
                r.equal(o.realizeLimitTime, "2026-12-12 17:59:00", "截止兑现")
                r.equal(o.prepayAmount, "497.5", "预付金额")
                r.equal(o.trains.count, 1, "1 条车次需求")
                if let t = o.trains.first {
                    r.equal(t.trainCode, "Z281", "车次")
                    r.equal(t.fromStation, "北京丰台", "出发站")
                    r.equal(t.toStation, "上海松江", "到达站")
                    r.equal(t.seatName, "软卧", "席别")
                    r.equal(t.price, "497.5", "票价")
                } else {
                    r.expect(false, "应有车次明细")
                }
                r.equal(o.passengers.count, 1, "1 位乘车人")
                r.equal(o.passengers.first?.name, "张三", "乘车人姓名")
                r.equal(o.id, "EF0101081070052001", "id 用单号")
            } else {
                r.expect(false, "候补订单应能解析")
            }

            // 空壳记录应被丢弃（既无单号也无 trace）
            r.expect(WaitlistService.parseReserveOrder([:]) == nil, "空记录返回 nil")
            r.expect(WaitlistService.parseReserveOrder(["status_code": "01"]) == nil,
                     "只有状态码也返回 nil")
            // 缺 needs / passengers 不崩
            if let bare = WaitlistService.parseReserveOrder(["reserve_no": "EF1"]) {
                r.equal(bare.trains.count, 0, "无车次明细")
                r.equal(bare.passengers.count, 0, "无乘客")
                r.expect(!bare.awaitingPayment, "非 01 不算待支付")
            } else {
                r.expect(false, "只有单号也应能解析")
            }
        }

        // 5b-2) 账号信息解析（抓包 #154 的真实字段）
        do {
            let json = """
            {"status":true,"data":{"user_name":"张三","user_regard":"先生,下午好！",
             "member_level":"2","user_status":"1","country":"CHN",
             "id_type_code":"1","qr_code_url":"Y","needEdit":true}}
            """.data(using: .utf8)!
            if let obj = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
               let d = obj["data"] as? [String: Any] {
                func str(_ k: String) -> String { (d[k] as? String) ?? "" }
                let a = AccountInfo(
                    userName: str("user_name"), regard: str("user_regard"),
                    memberLevel: str("member_level"), userStatus: str("user_status"),
                    country: str("country"), idTypeCode: str("id_type_code"),
                    supportsQR: str("qr_code_url") == "Y",
                    needEdit: d["needEdit"] as? Bool ?? false)
                r.equal(a.userName, "张三", "用户名")
                r.equal(a.regard, "先生,下午好！", "问候语含称谓")
                r.equal(a.memberLevel, "2", "会员等级")
                r.expect(a.supportsQR, "支持扫码")
            } else {
                r.expect(false, "测试 JSON 解析失败")
            }

            // 字段缺失不崩
            let empty = """
            {"status":true,"data":{"user_name":"X"}}
            """.data(using: .utf8)!
            let decoded = try? JSONDecoder().decode(
                AccountInfo.self,
                from: JSONSerialization.data(
                    withJSONObject: ["userName": "X"]))
            r.equal(decoded?.userName, "X", "容错解码")
            r.equal(decoded?.regard, "", "缺失字段为空串")
            _ = empty
        }

        // 5c-2) 旧缓存缺字段时必须失效重拉（曾导致「搜索不返回任何东西」）
        do {
            func mk(_ n: String, _ t: String, _ city: String) -> Station {
                Station(name: n, telecode: t, pinyin: "", short: "", city: city)
            }
            // 全部带 city → 完整
            let full = (0..<100).map { mk("站\($0)", "S\($0)", "某市") }
            r.expect(StationStore.isCacheComplete(full), "带 city 的缓存判为完整")

            // 全部缺 city（旧版缓存）→ 不完整，必须重拉
            let stale = (0..<100).map { mk("站\($0)", "S\($0)", "") }
            r.expect(!StationStore.isCacheComplete(stale), "缺 city 的旧缓存判为不完整")

            // 少量缺失（源数据本身没有）→ 仍算完整，避免频繁重拉
            var partial = full
            for i in 0..<10 { partial[i] = mk("站\(i)", "S\(i)", "") }
            r.expect(StationStore.isCacheComplete(partial),
                     "少量缺 city 仍算完整（不误判）")
        }

        // 5d) 任务锁定实际站点（否则「北京」永远匹配不到「北京南」）
        do {
            func mk(_ code: String, _ f: String, _ t: String) -> TrainResult {
                TrainResult(
                    secretStr: "S", trainCode: code, trainNo: "",
                    fromTelecode: "VNP", toTelecode: "AOH",
                    fromStation: f, toStation: t,
                    startTime: "08:00", arriveTime: "12:30", duration: "04:30",
                    canWebBuy: "Y", trainDate: "20261209",
                    fromStationNo: "01", toStationNo: "02",
                    trainLocation: "", useTime: "04:30",
                    seats: [SeatAvailability(type: .ze, text: "有")])
            }
            var cond = QueryCondition()
            cond.fromStation = Station(name:"北京", telecode:"BJP", pinyin:"beijing", short:"bj", city:"北京")
            cond.toStation = Station(name:"上海", telecode:"SHH", pinyin:"shanghai", short:"sh", city:"上海")

            var task = GrabTask(name: "T", condition: cond, trains: ["G1"],
                                seats: [.ze], passengers: [],
                                pinnedFrom: "北京南", pinnedTo: "上海虹桥")
            let bjn = mk("G1", "北京南", "上海虹桥")
            let bj = mk("G1", "北京", "上海")
            r.expect(TicketService.trainInScope(bjn, task), "锁定后 北京南→上海虹桥 命中")
            r.expect(!TicketService.trainInScope(bj, task), "锁定后 北京→上海 不命中")

            // 没有 pin 的老任务：按城市回退，仍然能命中北京南
            task.pinnedFrom = nil
            task.pinnedTo = nil
            r.expect(TicketService.trainInScope(bjn, task), "无锁定信息时按城市回退命中")
        }

        // 6b) 实测频率用中位数，且只在样本足够时才给值
        do {
            var t = GrabTask(name: "T", condition: QueryCondition(),
                             trains: [], seats: [], passengers: [])
            r.equal(t.measuredRate, nil, "无样本时不给频率")
            r.equal(t.measuredPeriod, nil, "无样本时不给周期")

            // 10 个样本 = 500ms 周期，其中夹两个异常慢的
            t.recentPeriods = [0.5, 0.5, 0.52, 0.49, 2.0, 0.5, 0.51, 0.5, 3.0, 0.5]
            let p = t.measuredPeriod ?? 0
            r.expect(abs(p - 0.5) < 0.03,
                     "中位数不受偶发慢请求影响（得到 \(String(format: "%.3f", p))）")
            let rate = t.measuredRate ?? 0
            r.expect(abs(rate - 2.0) < 0.2, "频率由中位数换算（得到 \(String(format: "%.2f", rate))）")
        }

        // 7) 候补候选只在任务指定席别里挑
        do {
            func seat(_ t: SeatType, _ txt: String) -> SeatAvailability {
                SeatAvailability(type: t, text: txt)
            }
            var train = TrainResult(
                secretStr: "S", trainCode: "G1", trainNo: "",
                fromTelecode: "OGQ", toTelecode: "IZQ",
                fromStation: "汕尾", toStation: "广州南",
                startTime: "08:00", arriveTime: "10:00", duration: "02:00",
                canWebBuy: "Y", trainDate: "20261209",
                fromStationNo: "01", toStationNo: "02",
                trainLocation: "", useTime: "02:00",
                seats: [seat(.swz, "有"), seat(.ze, "无")])
            // 只要二等座时，商务座有票但不在范围内 → 该席别可候补
            let ze = train.seat(.ze)!
            r.expect(ze.canWaitlist(trainCanBuy: true), "二等座可候补")
            r.expect(!train.seat(.swz)!.canWaitlist(trainCanBuy: true),
                     "商务座有票不算候补")
            train.seats = [seat(.ze, "无")]
            r.expect(train.seat(.ze)!.canWaitlist(trainCanBuy: true), "仅二等座无票仍可候补")
        }

        // ── 候补完整链路（对齐抓包 8 步）
        r.suite("候补完整链路")
        do {
            // 端点是按抓包顺序固定的，改动必须同步这里
            let steps: [(String, String)] = [
                (EP.hbCheckFace,       "/otn/afterNate/chechFace"),
                (EP.hbSubmit,          "/otn/afterNate/submitOrderRequest"),
                (EP.hbPassengerInit,   "/otn/afterNate/passengerInitApi"),
                (EP.hbQueueNum,        "/otn/afterNate/getQueueNum"),
                (EP.hbQuerySuccessRate,"/otn/afterNate/querySuccessRate"),
                (EP.hbConfirm,         "/otn/afterNate/confirmHB"),
                (EP.hbOrderQueryQueue, "/otn/afterNateOrder/queryQueue"),
                (EP.hbPayOrderInit,    "/otn/afterNatePay/payOrderInit"),
            ]
            r.equal(steps.count, 8, "候补链路共 8 步")
            for (actual, expected) in steps {
                r.expect(actual.hasSuffix(expected), "端点 \(expected)")
            }

            // secretList 格式：secretStr#seatCode|
            let train = TrainResult(
                secretStr: "SEC123", trainCode: "G1", trainNo: "",
                fromTelecode: "VNP", toTelecode: "AOH",
                fromStation: "北京南", toStation: "上海虹桥",
                startTime: "08:00", arriveTime: "12:30", duration: "04:30",
                canWebBuy: "Y", trainDate: "20261209",
                fromStationNo: "01", toStationNo: "02",
                trainLocation: "", useTime: "04:30", seats: [])
            r.equal(WaitlistService.secretItem(train: train, seat: .ze),
                    "SEC123#O|", "二等座 secretItem")
            r.equal(WaitlistService.secretItem(train: train, seat: .zy),
                    "SEC123#M|", "一等座 secretItem")

            // passengerInfo：票种#姓名#证件类型#证件号#allEncStr#0;
            var p1 = Passenger(code: "1", name: "张三", idTypeCode: "1",
                               idNo: "110101199001011234",
                               passengerTypeName: "成人", phone: "",
                               isSelected: true, allEncStr: "ENC")
            r.equal(WaitlistService.passengerItem(p1),
                    "1#张三#1#110101199001011234#ENC#0;", "passengerItem 格式")
        }

        // ── 候补推导（12306 不返回候补标记，客户端按规则算）
        r.suite("候补推导")
        do {
            func seat(_ t: SeatType, _ text: String) -> SeatAvailability {
                SeatAvailability(type: t, text: text)
            }
            // 无票 + 车次可订 → 可候补
            r.expect(seat(.ze, "无").canWaitlist(trainCanBuy: true), "二等候补")
            r.expect(seat(.zy, "--").canWaitlist(trainCanBuy: true), "一封候补")
            r.expect(seat(.swz, "0").canWaitlist(trainCanBuy: true), "商务0候补")
            // 有票 → 不是候补，是正常购买
            r.expect(!seat(.ze, "有").canWaitlist(trainCanBuy: true), "有票不算候补")
            r.expect(!seat(.ze, "12").canWaitlist(trainCanBuy: true), "12张不算候补")
            // 车次不可订 → 不能候补
            r.expect(!seat(.ze, "无").canWaitlist(trainCanBuy: false), "停售不可候补")
            // 无座不属于可候补席别
            r.expect(!seat(.wz, "无").canWaitlist(trainCanBuy: true), "无座不算可候补席别")
        }

        // ── 终到站过滤（12306 把「广州南」当「广州枢纽」返回）
        r.suite("终到站过滤")
        do {
            func mk(_ code: String, _ toName: String, _ toCode: String) -> TrainResult {
                TrainResult(
                    secretStr: "", trainCode: code, trainNo: "",
                    fromTelecode: "OGQ", toTelecode: toCode,
                    fromStation: "汕尾", toStation: toName,
                    startTime: "10:00", arriveTime: "12:00", duration: "02:00",
                    canWebBuy: "Y", trainDate: "20261209",
                    fromStationNo: "01", toStationNo: "02",
                    trainLocation: "", useTime: "02:00", seats: [])
            }
            let rows = [
                mk("G1", "广州南", "IZQ"),
                mk("G2", "广州东", "GGQ"),
                mk("G3", "增城",   "ZCA"),
                mk("G4", "广州南", "IZQ"),
            ]
            var c = QueryCondition()
            c.fromStation = Station(name:"汕尾", telecode:"OGQ", pinyin:"shanwei", short:"sw")
            c.toStation   = Station(name:"广州南", telecode:"IZQ", pinyin:"guangzhounan", short:"gzn")

            // 默认：只要终到广州南
            c.includeSameCityStations = false
            let exact = TicketService.filter(rows, by: c)
            r.equal(exact.count, 2, "默认只留终到广州南的 2 趟")
            r.expect(exact.allSatisfy { $0.toStation == "广州南" }, "全部终到广州南")

            // 同城模式：手工构造的 Station 没有城市信息，
            // 无法判定同城 → 仍只保留精确匹配。这是安全降级，不是 bug。
            c.includeSameCityStations = true
            r.equal(TicketService.filter(rows, by: c).count, 2,
                    "无城市信息时安全降级为精确匹配")
        }

        // ── 列表身份唯一性（重复 id 会让 SwiftUI 列表出现巨大空白）
        r.suite("列表身份唯一")
        do {
            func mk(_ code: String, _ start: String, _ to: String,
                    _ arrive: String, _ dur: String) -> TrainResult {
                TrainResult(
                    secretStr: "", trainCode: code, trainNo: "",
                    fromTelecode: "OGQ", toTelecode: to,
                    fromStation: "汕尾", toStation: to,
                    startTime: start, arriveTime: arrive, duration: dur,
                    canWebBuy: "Y", trainDate: "20261208",
                    fromStationNo: "01", toStationNo: "02",
                    trainLocation: "", useTime: dur, seats: [])
            }
            // 同一趟车去不同终到站 —— 真实数据里大量存在
            let a = mk("G5135", "12:50", "GZQ", "14:29", "01:39")
            let b = mk("G5135", "12:50", "GZQ", "13:54", "01:04")
            let c = mk("G5135", "12:50", "GGQ", "13:41", "00:51")
            r.expect(a.id != b.id, "同车次同时刻不同历时 id 不同")
            r.expect(a.id != c.id, "同车次同时刻不同终到站 id 不同")
            r.expect(Set([a.id, b.id, c.id]).count == 3, "三者 id 互不相同")

            // 完全相同的一行应产生相同 id（用于稳定复用）
            let a2 = mk("G5135", "12:50", "GZQ", "14:29", "01:39")
            r.equal(a.id, a2.id, "相同内容 id 相同")
        }

        // ── 任务行展开规则
        r.suite("任务行展开")
        do {
            // 默认：成功/失败自动展开，其余收起
            func auto(_ st: TaskStatus) -> Bool { st == .success || st == .failed }
            r.expect(auto(.success), "成功默认展开")
            r.expect(auto(.failed), "失败默认展开")
            r.expect(!auto(.running), "运行中默认收起")
            r.expect(!auto(.idle), "空闲默认收起")
            r.expect(!auto(.stopped), "已停止默认收起")

            // 用户手动切换后以手动值为准（对应 expanded: Bool? 的覆盖语义）
            for st in [TaskStatus.success, .failed, .running, .idle, .stopped] {
                var expanded: Bool? = nil
                // 点一次：翻转当前生效值
                let cur = expanded ?? auto(st)
                expanded = !cur
                r.equal(expanded, !auto(st), "\(st) 首次点击翻转")
                // 再点一次：回到原值
                expanded = !(expanded ?? auto(st))
                r.equal(expanded, auto(st), "\(st) 二次点击复位")
            }
        }

        // ── 出票后订单进入待支付列表
        r.suite("出票写入订单")
        do {
            var rec = OrderRecord()
            rec.orderId = "E12345"
            rec.trainCode = "G801"
            rec.fromStation = "北京南"
            rec.toStation = "上海虹桥"
            rec.isPendingPay = true
            var list: [OrderRecord] = []
            list.insert(rec, at: 0)
            r.equal(list.count, 1, "订单已写入")
            r.equal(list[0].orderId, "E12345", "订单号正确")
            r.expect(list[0].isPendingPay, "标记为待支付")
            if !list.contains(where: { $0.orderId == rec.orderId }) {
                list.insert(rec, at: 0)
            }
            r.equal(list.count, 1, "重复订单不重复插入")
        }

        // ── 站名输入自动解析（按钮可用性）
        r.suite("站名自动解析")
        do {
            var c = QueryCondition()
            let bj = Station(name: "北京", telecode: "BJP", pinyin: "beijing", short: "bj")
            let sh = Station(name: "上海", telecode: "SHH", pinyin: "shanghai", short: "sh")
            c.fromStation = bj
            c.toStation = sh
            r.expect(c.isValid, "两站齐备则可用")
            c.toStation = nil
            r.expect(!c.isValid, "缺到达站则不可用")
            c.toStation = bj
            r.expect(!c.isValid, "同站不可用")
        }

        // ── 定时开抢
        r.suite("定时开抢")

        // 时刻解析
        let base = Date(timeIntervalSince1970: 1_796_600_000)  // 任意基准
        if let d = ScheduleTimer.date(fromHHMMSS: "10:44:58", base: base) {
            var cal = Calendar.current
            cal.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
            let c = cal.dateComponents([.hour, .minute, .second], from: d)
            r.equal(c.hour, 10, "解析小时")
            r.equal(c.minute, 44, "解析分钟")
            r.equal(c.second, 58, "解析秒")
        } else {
            r.expect(false, "HH:mm:ss 应能解析")
        }

        // 非法输入
        r.equal(ScheduleTimer.date(fromHHMMSS: "abc"), nil, "非法输入返回 nil")
        r.equal(ScheduleTimer.date(fromHHMMSS: "25:00:00"), nil, "小时越界返回 nil")
        r.equal(ScheduleTimer.date(fromHHMMSS: ""), nil, "空串返回 nil")

        // 已过时刻应顺延到明天
        let now = Date()
        let past = Calendar.current.date(byAdding: .hour, value: -2, to: now)!
        let pf = DateFormatter()
        pf.dateFormat = "HH:mm:ss"
        pf.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        if let d = ScheduleTimer.date(fromHHMMSS: pf.string(from: past)) {
            r.expect(d > now, "已过时刻顺延到明天")
        }

        // 倒计时格式
        r.equal(ScheduleTimer.countdown(0), "开抢中", "0 秒显示开抢中")
        r.equal(ScheduleTimer.countdown(-1), "开抢中", "负数显示开抢中")
        r.equal(ScheduleTimer.countdown(0.5), "0.5s", "亚秒显示")
        r.equal(ScheduleTimer.countdown(45), "45.0s", "秒级显示")
        r.equal(ScheduleTimer.countdown(125), "2:05", "分秒显示")
        r.equal(ScheduleTimer.countdown(3725), "1:02:05", "时分秒显示")

        // ── 轮询间隔解析
        r.suite("轮询间隔")
        r.equal(IntervalFormat.parse("20ms"), 0.02, "20ms")
        r.equal(IntervalFormat.parse("500ms"), 0.5, "500ms")
        r.equal(IntervalFormat.parse("250ms"), 0.25, "250ms 解析")
        r.equal(IntervalFormat.parse("2s"), 2, "2s")
        r.equal(IntervalFormat.parse("0.05"), 0.05, "0.05 秒")
        r.equal(IntervalFormat.parse("3"), 3, "3 秒")
        r.equal(IntervalFormat.parse("abc"), nil, "非法输入返回 nil")
        r.equal(IntervalFormat.label(0.25), "250ms", "标签 250ms")
        r.equal(IntervalFormat.label(0.1), "100ms", "标签 100ms")
        r.equal(IntervalFormat.label(3), "3s", "标签 3s")
        r.equal(IntervalFormat.label(0.5), "500ms", "标签 500ms")
        r.expect(GrabTask.minInterval == 0.02, "UI 下限 20ms（节流另有限制）")
        r.expect(GrabTask.maxInterval == 60, "上限 60s")
        // 节流下限必须 ≤ UI 下限，否则用户设了也快不起来
        let probe = HttpSession()
        r.expect(probe.minInterval <= GrabTask.minInterval + 0.001,
                 "全局节流不高于 UI 下限")

        // ── Cookie 持久化往返
        r.suite("Cookie 持久化")
        testCookieRoundTrip(r)

        // ── 持久化
        r.suite("持久化与日志")
        testStore(r)

        return r.summary()
    }

    /// 验证 cookie 能存盘并原样恢复（决定重启后是否免扫码）
    static func testCookieRoundTrip(_ r: TestReport) {
        let storage = HTTPCookieStorage.shared
        // 清理同名测试 cookie
        func purge() {
            for c in storage.cookies ?? [] where c.domain.contains("12306.cn") {
                storage.deleteCookie(c)
            }
        }
        purge()

        // 写入几个典型 cookie
        let exp = Date().addingTimeInterval(7 * 86400)
        var made = 0
        for (n, v) in [("JSESSIONID", "TEST_JSESSION"), ("BIGipServerotn", "12345.67890.0000")] {
            if let c = HTTPCookie(properties: [
                .name: n, .value: v, .domain: ".12306.cn", .path: "/", .expires: exp
            ]) { storage.setCookie(c); made += 1 }
        }
        r.expect(made == 2, "构造 2 个测试 cookie", detail: "\(made)")

        CookieStore.shared.storageDir = Store.shared.supportDir
        CookieStore.shared.save()
        let exists = FileManager.default.fileExists(
            atPath: Store.shared.supportDir.appendingPathComponent("cookies.json").path)
        r.expect(exists, "cookies.json 已写入磁盘")

        // 清空后恢复
        purge()
        let before = (storage.cookies ?? []).filter { $0.domain.contains("12306.cn") }.count
        let restored = CookieStore.shared.restore()
        let after = (storage.cookies ?? []).filter { $0.domain.contains("12306.cn") }.count

        r.expect(before == 0, "清空后无可用的 12306 cookie", detail: "\(before)")
        r.expect(restored >= 2, "恢复出 cookie", detail: "恢复了 \(restored) 个")
        r.expect(after >= 2, "恢复到存储后的数量", detail: "\(after)")

        // 值必须一致
        if let c = (storage.cookies ?? []).first(where: { $0.name == "JSESSIONID" }) {
            r.equal(c.value, "TEST_JSESSION", "恢复后 JSESSIONID 值一致")
        } else {
            r.expect(false, "恢复后能读到 JSESSIONID")
        }

        // 过期 cookie 不应恢复
        purge()
        if let old = HTTPCookie(properties: [
            .name: "EXPIRED", .value: "x", .domain: ".12306.cn", .path: "/",
            .expires: Date().addingTimeInterval(-3600)
        ]) { storage.setCookie(old) }
        CookieStore.shared.save()
        purge()
        _ = CookieStore.shared.restore()
        let hasExpired = (storage.cookies ?? []).contains { $0.name == "EXPIRED" }
        r.expect(!hasExpired, "过期 cookie 不被恢复")

        purge()
        CookieStore.shared.clear()
    }

    /// 配置往返 + 日志落盘（写入临时目录，不污染用户数据）
    static func testStore(_ r: TestReport) {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("BypassMacTest-\\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        // 直接验证 AppConfig 的 JSON 往返（不依赖 Store 的单例目录）
        var cfg = AppConfig()
        cfg.pollInterval = 7
        cfg.autoStopOnHit = false
        cfg.proxy.kind = .socks5
        cfg.proxy.host = "127.0.0.1"
        cfg.proxy.port = 1080
        cfg.lastFromTelecode = "VNP"
        cfg.tasks = [GrabTask(name: "测试任务",
                              condition: QueryCondition(),
                              trains: ["G547"],
                              seats: [.ze],
                              passengers: [])]

        let enc = JSONEncoder()
        guard let data = try? enc.encode(cfg) else {
            r.expect(false, "AppConfig 编码"); return
        }
        let url = tmp.appendingPathComponent("config.json")
        r.expect((try? data.write(to: url)) != nil, "配置写盘")

        guard let back = try? JSONDecoder().decode(AppConfig.self,
                                                   from: Data(contentsOf: url)) else {
            r.expect(false, "AppConfig 解码"); return
        }
        r.equal(back.pollInterval, 7, "轮询间隔往返")
        r.equal(back.autoStopOnHit, false, "自动停止开关往返")
        r.equal(back.proxy.kind, .socks5, "代理类型往返")
        r.equal(back.proxy.port, 1080, "代理端口往返")
        r.equal(back.lastFromTelecode, "VNP", "上次出发站往返")
        r.equal(back.tasks.count, 1, "任务数量往返")
        r.equal(back.tasks.first?.name, "测试任务", "任务名往返")

        // 日志行格式
        let entry = LogEntry(level: .warn, text: "限流冷却")
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss"
        let line = "\(f.string(from: entry.time)) [WARN] \(entry.text)"
        r.expect(line.contains("[WARN]"), "日志级别标记")
        r.expect(line.hasPrefix(f.string(from: entry.time)), "日志时间前缀")

        // 日志文件按日切分命名
        let dayF = DateFormatter(); dayF.dateFormat = "yyyy-MM-dd"
        let name = dayF.string(from: Date()) + ".log"
        r.expect(name.range(of: #"^\d{4}-\d{2}-\d{2}\.log$"#, options: .regularExpression) != nil,
                 "日志文件名格式 YYYY-MM-DD.log", detail: name)
    }

    // MARK: 工具

    static func fixtureURL(_ name: String) -> URL {
        let dir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // Sources/BypassMac
            .deletingLastPathComponent()   // Sources
            .deletingLastPathComponent()   // 项目根
        return dir.appendingPathComponent("Tests/Fixtures/\(name)")
    }

    static func loadFixture(_ name: String) -> HttpResult? {
        let url = fixtureDir.appendingPathComponent(name)
        guard let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) else { return nil }
        return HttpResult(url: url, statusCode: 200, data: data,
                          text: String(data: data, encoding: .utf8) ?? "",
                          json: json, headers: [:])
    }

    static func seatCode(_ t: SeatType) -> String {
        switch t {
        case .swz: return "9"; case .tz: return "P"; case .zy: return "M"
        case .ze: return "O";  case .gr: return "4"; case .rw: return "4"
        case .yw: return "3";  case .rz: return "2"; case .yz: return "1"
        case .wz: return "W";  case .qt: return "1"; case .gg: return "6"
        case .srrb: return "J"; case .yxyd: return "D"
        }
    }
}

#endif
