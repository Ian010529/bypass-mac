import Foundation
import BypassNet
import BypassDomain

/// 下单流程。
///
/// 参数名严格对齐 12306 前端 JS（`queryLeftTicket_end_js.js`，scriptVersion 1.95066）
/// 的实际请求，而非文档或第三方经验：
///
///   getQueueCountAsync        train_date, train_no, stationTrainCode, seatType,
///                             fromStationTelecode, toStationTelecode, leftTicket,
///                             purpose_codes, isCheckOrderInfo
///   confirmSingleForQueueAsys passengerTicketStr, oldPassengerStr, randCode,
///                             purpose_codes, key_check_isChange, leftTicketStr,
///                             train_location, choose_seats, seatDetailType
///   confirmSingle             passengerTicketStr, oldPassengerStr, tour_flag,
///                             randCode, purpose_codes, key_check_isChange,
///                             train_location, choose_seats, seatDetailType
///
/// 注意差异：排队版带 leftTicketStr 且**不带 tour_flag**；
/// 同步出票版带 tour_flag 且**不带 leftTicketStr**。混用会被服务端拒绝。
///
/// 所有 POST 由 12306 前端全局包装附加 `REPEAT_SUBMIT_TOKEN`（见 JS 中
/// `r.REPEAT_SUBMIT_TOKEN=a`），故此处显式传入。
public final class OrderService {
    private let http: HttpSession
    public var logger: ((LogLevel, String, String?) -> Void)?

    public init(http: HttpSession) { self.http = http }

    public struct Context {
        public var repeatToken: String = ""
        public var leftTicketStr: String = ""
        public var keyCheckIsChange: String = ""
        public var trainLocation: String = ""
        /// 页面里的 purpose_codes（下单页固定为 "00"）
        public var purposeCodes: String = "00"
        /// 用户选择的票种：ADULT / 0X00。决定 submitOrderRequest 的
        /// purpose_codes 与 passengerTicketStr 的票种段（1=成人 3=学生）。
        public var userPurpose: String = "ADULT"
        public var trainDate: String = ""
        public var trainNo: String = ""
        public var stationTrainCode: String = ""
        public var fromTelecode: String = ""
        public var toTelecode: String = ""
        /// getQueueCount 返回的排队位置（0 = 未知）
        public var queuePosition: Int = 0
        /// getQueueCount 返回的余票文本
        public var queueTicket: String = ""

        public init(repeatToken: String = "", leftTicketStr: String = "", keyCheckIsChange: String = "", trainLocation: String = "", purposeCodes: String = "00", userPurpose: String = "ADULT", trainDate: String = "", trainNo: String = "", stationTrainCode: String = "", fromTelecode: String = "", toTelecode: String = "",
                    queuePosition: Int = 0, queueTicket: String = "") {
            self.repeatToken = repeatToken
            self.leftTicketStr = leftTicketStr
            self.keyCheckIsChange = keyCheckIsChange
            self.trainLocation = trainLocation
            self.purposeCodes = purposeCodes
            self.userPurpose = userPurpose
            self.trainDate = trainDate
            self.trainNo = trainNo
            self.stationTrainCode = stationTrainCode
            self.fromTelecode = fromTelecode
            self.toTelecode = toTelecode
            self.queuePosition = queuePosition
            self.queueTicket = queueTicket
        }
    }
    // MARK: 1. initDc

    /// 从 initDc 页面 HTML 抠出 REPEAT_SUBMIT_TOKEN 与 ticketInfoForPassengerForm
    public func initDc() async throws -> Context {
        try await initDc(into: Context())
    }

    /// 初始化下单页。会保留传入 ctx 已有的字段（如 submit 写入的 trainNo）。
    public func initDc(into base: Context) async throws -> Context {
        var ctx = base
        let res = try await http.get(EP.initDc, referer: EP.base + "/otn/leftTicket/init")
        let html = res.text

        if let r = html.range(of: "globalRepeatSubmitToken") {
            let tail = html[r.upperBound...]
            if let q1 = tail.firstIndex(of: "'") {
                let after = tail[tail.index(after: q1)...]
                if let q2 = after.firstIndex(of: "'") {
                    ctx.repeatToken = String(after[..<q2])
                }
            }
        }
        guard !ctx.repeatToken.isEmpty else {
            throw HttpError.sessionExpired("未能初始化下单页（可能登录已过期）")
        }

        // ticketInfoForPassengerForm 是 **JavaScript 对象字面量（单引号）**，
        // 不是合法 JSON，JSONSerialization 会解析失败并让所有字段变空。
        // 抓包实测格式：
        //   'key_check_isChange':'0CF527C4547040A4C1AE618230A3F8794E160D7FAAE7EEF5BE2857A2'
        //   'leftTicketStr':'Uq%2FhiTYSgUeYcQyzidOLIKS3e7KV0ic%2Bel6yHBT1tjHkjbunzVNRP3hNsTY%3D'
        //   'purpose_codes':'00'
        // 因此改用「单引号键值」正则直接抽取。
        func field(_ key: String, in text: String) -> String? {
            // 允许值中出现转义引号
            let pat = "'" + NSRegularExpression.escapedPattern(for: key) + "'\\s*:\\s*'((?:[^'\\\\]|\\\\.)*)'"
            guard let re = try? NSRegularExpression(pattern: pat) else { return nil }
            let ns = text as NSString
            guard let m = re.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
                  m.numberOfRanges > 1 else { return nil }
            return ns.substring(with: m.range(at: 1))
        }

        if let r = html.range(of: "ticketInfoForPassengerForm") {
            let tail = String(html[r.upperBound...])
            ctx.leftTicketStr   = field("leftTicketStr", in: tail) ?? ""
            ctx.keyCheckIsChange = field("key_check_isChange", in: tail) ?? ""
            ctx.purposeCodes    = field("purpose_codes", in: tail) ?? "00"

            // train_location 在原版 HTML 里常是 null，需从余票行的第 15 字段取，
            // 调用方会在 queueCount 时用 train.trainLocation 兜底。
            if let loc = field("train_location", in: tail), loc != "null" {
                ctx.trainLocation = loc
            }
            if let tn = field("train_no", in: tail), tn != "null" {
                ctx.trainNo = tn
            }
            if let stc = field("station_train_code", in: tail), stc != "null" {
                ctx.stationTrainCode = stc
            }
        }

        // 诊断：HTML 规模与关键片段，便于定位字段缺失原因
        let hasForm = html.contains("ticketInfoForPassengerForm")
        let hasLT = html.contains("leftTicketStr")
        let hasKC = html.contains("key_check_isChange")
        logger?(.info, "initDc 完成",
                "html=\(html.count)字符 form=\(hasForm) leftTicket=\(hasLT) keyCheck=\(hasKC) "
                + "token=\(ctx.repeatToken.prefix(8))… leftTicketStr=\(ctx.leftTicketStr.count)字符")
        if ctx.leftTicketStr.isEmpty, hasForm {
            if let r = html.range(of: "ticketInfoForPassengerForm") {
                logger?(.warn, "ticketInfoForPassengerForm 附近内容",
                        String(html[r.upperBound...].prefix(400)))
            }
        }
        return ctx
    }

    // MARK: 2. submitOrderRequest

    public func submit(train: TrainResult, cond: QueryCondition, ctx: Context) async throws -> Context {
        var c = ctx
        // 12306 校验参数顺序，必须用有序 POST。
        // Dictionary 字面量的遍历顺序在 Swift 里是按哈希随机化的，
        // 同一份代码不同进程可能发出不同顺序的请求体。
        let res = try await http.postFormOrdered(EP.submitOrderRequest, [
            // secretStr 原始值已是百分号编码，这里先解码；
            // postFormOrdered 会再统一编码一次，避免 %252B 双重编码。
            ("secretStr", train.secretStr.removingPercentEncoding ?? train.secretStr),
            ("train_date", cond.dateString),
            ("back_train_date", Self.dateString(Date())),
            ("tour_flag", "dc"),
            // 不能写死 ADULT：买学生票时必须传 0X00，否则 12306 按成人票校验会拒
            ("purpose_codes", cond.purposeCode),
            ("query_from_station_name", train.fromStation),
            ("query_to_station_name", train.toStation),
            // 抓包实测：原版会带这两项（空值也要带），缺省可能被拒
            ("bed_level_info", ""),
            ("seat_discount_info", train.seatDiscountInfo),
            ("undefined", "")
        ], referer: EP.base + "/otn/leftTicket/init")

        guard res.bool("status") == true else {
            let msg = res.str("messages") ?? res.str("message") ?? String(res.text.prefix(160))
            throw HttpError.unexpected("提交订单被拒: \(msg)")
        }
        c.userPurpose = cond.purposeCode
        c.trainDate = cond.dateString
        c.trainNo = train.trainNo
        c.stationTrainCode = train.trainCode
        c.fromTelecode = train.fromTelecode
        c.toTelecode = train.toTelecode
        if c.trainLocation.isEmpty { c.trainLocation = train.trainLocation }
        logger?(.info, "submitOrderRequest 通过 (\(train.trainCode))", nil)
        return c
    }

    // MARK: 2.5 checkOrderInfo
    //
    // 抓包实测：原版在 submitOrderRequest 之后、getQueueCount 之前必调此接口。
    // 它会校验乘客与席别，返回 submitStatus；跳过它直接占座会被拒绝。
    //
    //   POST /otn/confirmPassenger/checkOrderInfo
    //     cancel_flag=2
    //     bed_level_order_num=000000000000000000000000000000
    //     passengerTicketStr=O,0,1,<姓名>,1,<证件>,<手机>,N,<加密串>
    //     oldPassengerStr=<姓名>,1,<证件>,1_
    //     tour_flag=dc
    //     whatsSelect=1
    //     randCode=
    //     sessionId=
    //     sig=
    //     scene=nc_login
    //     REPEAT_SUBMIT_TOKEN=<token>
    //     _json_att=
    public func checkOrder(passengers: [Passenger], seat: SeatType,
                    ctx: Context) async throws -> Context {
        let ticketStr = passengers.map { $0.ticketStr(seat: seat,
                                                      purposeCode: ctx.userPurpose) }.joined(separator: "_")
        let oldStr = passengers.map { $0.oldStr(purposeCode: ctx.userPurpose) }.joined()

        // 顺序与抓包一致：Dictionary 无序，必须用有序 POST
        let params: [(String, String)] = [
            ("cancel_flag", "2"),
            ("bed_level_order_num", "000000000000000000000000000000"),
            ("passengerTicketStr", ticketStr),
            ("oldPassengerStr", oldStr),
            ("tour_flag", "dc"),
            ("whatsSelect", "1"),
            ("randCode", ""),
            ("sessionId", ""),
            ("sig", ""),
            ("scene", "nc_login"),
            ("REPEAT_SUBMIT_TOKEN", ctx.repeatToken),
            ("_json_att", "")
        ]

        let res = try await http.postFormOrdered(
            EP.checkOrderInfo, params,
            referer: EP.base + "/otn/confirmPassenger/initDc")

        guard let data = res.obj("data") else {
            throw HttpError.unexpected("checkOrderInfo 无 data: \(res.text.prefix(160))")
        }
        if data.looseBool("submitStatus") != true {
            let msg = data.looseStr("errMsg") ?? "订单校验未通过"
            throw HttpError.unexpected("checkOrderInfo 拒绝: \(msg)")
        }
        logger?(.info, "checkOrderInfo 通过（乘客 \(passengers.count) 人）", nil)
        return ctx
    }

    // MARK: 3. getQueueCountAsync

    public func queueCount(train: TrainResult, seat: SeatType, ctx: Context) async throws -> Context {
        // 抓包实测（2026-12-07 原版 Bypass）参数与顺序：
        //   train_date, train_no, stationTrainCode, seatType,
        //   fromStationTelecode, toStationTelecode, leftTicket,
        //   purpose_codes, train_location, REPEAT_SUBMIT_TOKEN
        // 注意：**没有** isCheckOrderInfo，但**有** train_location。
        let params: [(String, String)] = [
            ("train_date", Self.gmtDate()),
            ("train_no", ctx.trainNo.isEmpty ? train.trainNo : ctx.trainNo),
            ("stationTrainCode", ctx.stationTrainCode.isEmpty ? train.trainCode : ctx.stationTrainCode),
            ("seatType", seat.ticketCode),
            ("fromStationTelecode", ctx.fromTelecode.isEmpty ? train.fromTelecode : ctx.fromTelecode),
            ("toStationTelecode", ctx.toTelecode.isEmpty ? train.toTelecode : ctx.toTelecode),
            ("leftTicket", ctx.leftTicketStr),
            ("purpose_codes", ctx.purposeCodes.isEmpty ? "00" : ctx.purposeCodes),
            ("train_location", ctx.trainLocation.isEmpty ? train.trainLocation : ctx.trainLocation),
            ("REPEAT_SUBMIT_TOKEN", ctx.repeatToken)
        ]

        var res = try await http.postFormOrdered(EP.getQueueCount, params,
                                                referer: EP.base + "/otn/confirmPassenger/initDc")
        if res.dict?["data"] == nil {
            // 同步端点多一个 _json_att，放在末尾
            let fb = params + [("_json_att", "")]
            res = try await http.postFormOrdered(EP.getQueueCountSync, fb,
                                                referer: EP.base + "/otn/confirmPassenger/initDc")
        }

        guard let data = res.obj("data") else {
            throw HttpError.unexpected("getQueueCount 无 data: \(res.text.prefix(160))")
        }
        if data.looseBool("isRelogin") == true || data.looseStr("isRelogin") == "Y" {
            throw HttpError.sessionExpired("登录已过期，请重新扫码登录")
        }
        let countRaw = (data["count"] as? String) ?? String(describing: data["count"] ?? "?")
        let ticket = (data["ticket"] as? String) ?? "?"
        var out = ctx
        out.queuePosition = Self.intValue(data["count"])
        out.queueTicket = (ticket == "?") ? "" : ticket
        logger?(.info, "排队人数 \(countRaw)，余票 \(ticket)", nil)
        return out
    }

    // MARK: 4. 占座 / 排队

    /// 优先排队版（Asys），失败回退旧排队接口与同步出票接口。
    public func confirm(passengers: [Passenger], seat: SeatType, ctx: Context) async throws -> Context {
        let ticketStr = passengers.map { $0.ticketStr(seat: seat,
                                                      purposeCode: ctx.userPurpose) }.joined(separator: "_")
        let oldStr = passengers.map { $0.oldStr(purposeCode: ctx.userPurpose) }.joined()

        // 抓包实测 confirmSingleForQueue 完整参数（原版顺序）：
        //   passengerTicketStr, oldPassengerStr, randCode, purpose_codes,
        //   key_check_isChange, leftTicketStr, train_location, choose_seats,
        //   seatDetailType, is_jy, is_cj, encryptedData, whatsSelect,
        //   roomType, dwAll, REPEAT_SUBMIT_TOKEN
        // 顺序严格照抓包。Dictionary 无序，这里必须用有序数组，
        // 否则同一份代码每次发出的请求体顺序都不同，服务端可能直接拒。
        let full: [(String, String)] = [
            ("passengerTicketStr", ticketStr),
            ("oldPassengerStr", oldStr),
            ("randCode", ""),
            ("purpose_codes", ctx.purposeCodes.isEmpty ? "00" : ctx.purposeCodes),
            ("key_check_isChange", ctx.keyCheckIsChange),
            ("leftTicketStr", ctx.leftTicketStr),
            ("train_location", ctx.trainLocation),
            ("choose_seats", ""),
            ("seatDetailType", "000"),
            ("is_jy", "N"),
            ("is_cj", "Y"),
            ("encryptedData", ""),
            ("whatsSelect", "1"),
            ("roomType", "00"),
            ("dwAll", "N"),
            ("REPEAT_SUBMIT_TOKEN", ctx.repeatToken)
        ]

        var attempts: [(String, [(String, String)])] = []

        // 1) 主路径：确认页「提交订单」走的排队接口
        attempts.append((EP.confirmQueue, full))

        // 2) 回退：同步占座（带 tour_flag，不带 leftTicketStr）
        let direct = full.filter { $0.0 != "leftTicketStr" }
                       + [("tour_flag", "dc"), ("_json_att", "")]
        attempts.append((EP.confirmDirect, direct))

        // 3) 再回退：旧版 asys 端点
        attempts.append((EP.confirmSingleQueue, full))

        var lastMsg = "占座失败"
        for (url, params) in attempts {
            do {
                let res = try await http.postFormOrdered(url, params,
                                                        referer: EP.base + "/otn/confirmPassenger/initDc")
                let data = res.obj("data")
                let ok = data?.looseBool("submitStatus") ?? false
                if ok {
                    logger?(.info, "占座成功（\(url.suffix(20))）", nil)
                    return ctx
                }
                lastMsg = (data?["errMsg"] as? String) ?? res.str("messages") ?? "未知原因"
                logger?(.warn, "占座未通过 \(url.suffix(16)): \(lastMsg)", nil)
                if lastMsg.contains("余票不足") { break }
            } catch {
                lastMsg = error.localizedDescription
                logger?(.warn, "占座请求异常: \(lastMsg)", nil)
            }
        }
        throw HttpError.unexpected(lastMsg)
    }

    // MARK: 5. queryOrderWaitTime

    /// 查询出票排队状态。
    /// 返回 (订单号, 下次等待秒数, 是否仍在排队, 队列位置, 前面人数)
    public func waitForOrder(ctx: Context) async throws -> (String?, Int, Bool, Int, Int) {
        let random = "\(Int(Date().timeIntervalSince1970 * 1000))"
        let res = try await http.get(EP.queryOrderWaitTime, params: [
            "random": random,
            "tourFlag": "dc",
            "_json_att": "",
            "REPEAT_SUBMIT_TOKEN": ctx.repeatToken
        ], referer: EP.base + "/otn/confirmPassenger/initDc")

        guard let data = res.obj("data") else { return (nil, 3, true, 0, 0) }
        if let orderId = data["orderId"] as? String, !orderId.isEmpty {
            return (orderId, 0, false, 0, 0)
        }
        let wait = (data["waitTime"] as? Int) ?? Int((data["waitTime"] as? String) ?? "3") ?? 3
        if let msg = data["msg"] as? String, !msg.isEmpty,
           data.looseBool("queryOrderWaitTimeStatus") == false {
            throw HttpError.unexpected(msg)
        }
        // 抓包 #714 实测字段：count = 队列位置，waitCount = 前面还有多少人
        let pos = Self.intValue(data["count"])
        let ahead = Self.intValue(data["waitCount"])
        return (nil, max(wait, 1), true, pos, ahead)
    }

    /// 容错取整（服务端有时给 Int，有时给 String）
    static func intValue(_ v: Any?) -> Int {
        if let n = v as? Int { return n }
        if let s = v as? String { return Int(s) ?? 0 }
        if let d = v as? Double { return Int(d) }
        return 0
    }

    /// 出票结果确认。抓包实测：
    ///   POST /otn/confirmPassenger/resultOrderForDcQueue
    ///     orderSequence_no=<订单号>
    ///     _json_att=
    ///     REPEAT_SUBMIT_TOKEN=<token>
    ///   → {"data":{"submitStatus":true}}
    public func confirmResult(orderNo: String, ctx: Context) async -> Bool {
        do {
            let res = try await http.postFormOrdered(EP.resultOrderForDcQueue, [
                ("orderSequence_no", orderNo),
                ("_json_att", ""),
                ("REPEAT_SUBMIT_TOKEN", ctx.repeatToken)
            ], referer: EP.base + "/otn/confirmPassenger/initDc")
            let ok = res.obj("data")?.looseBool("submitStatus") == true
            logger?(ok ? .info : .warn,
                    ok ? "resultOrderForDcQueue 确认成功" : "resultOrderForDcQueue 未返回 submitStatus",
                    String(res.text.prefix(160)))
            return ok
        } catch {
            logger?(.warn, "resultOrderForDcQueue 失败：\(error.localizedDescription)", nil)
            return false
        }
    }

    // MARK: 完整下单

    /// 完整下单。
    ///
    /// - Parameter onProgress: 进度回调。**必须是 `@MainActor`**：
    ///   `placeOrder` 是非隔离的，实测跑在后台线程
    ///   （线程探针 main=false）。回调里要改的是界面状态
    ///   （`@Published tasks`），如果直接在后台线程改，
    ///   属于跨线程写 MainActor 状态——SwiftUI 可能不重绘，
    ///   也可能直接崩。这里用 `@MainActor @Sendable` 强制跳回主线程。
    public func placeOrder(train: TrainResult, seat: SeatType, passengers: [Passenger],
                    cond: QueryCondition, maxWait: TimeInterval = 120,
                    onProgress: (@MainActor @Sendable (OrderProgress) -> Void)? = nil) async throws -> OrderResult {
        // 顺序必须与浏览器一致（抓包 #663 → #664）：
        //   1) submitOrderRequest  让服务端接受本次订单请求
        //   2) initDc              返回完整下单页（含 leftTicketStr/key_check_isChange）
        // 若先 initDc 再 submit，initDc 只会返回 26K 的空壳页，
        // 后续 checkOrderInfo 必然被拒（"系统繁忙"）。
        var ctx = Context()
        await onProgress?(.submitting)
        ctx = try await submit(train: train, cond: cond, ctx: ctx)
        await onProgress?(.preparing)
        ctx = try await initDc(into: ctx)
        await onProgress?(.verifying)
        ctx = try await checkOrder(passengers: passengers, seat: seat, ctx: ctx)
        ctx = try await queueCount(train: train, seat: seat, ctx: ctx)
        await onProgress?(.queued(position: ctx.queuePosition, ticket: ctx.queueTicket))
        await onProgress?(.reserving)
        ctx = try await confirm(passengers: passengers, seat: seat, ctx: ctx)

        let deadline = Date().addingTimeInterval(maxWait)
        var lastPos = 0
        while Date() < deadline {
            let (orderId, wait, pending, pos, ahead) = try await waitForOrder(ctx: ctx)
            if let id = orderId {
                // 抓包 #718：拿到 orderId 后原版还会调 resultOrderForDcQueue 确认。
                // 不做这步订单可能仍处于「待确认」状态。
                await onProgress?(.confirming)
                let confirmed = await confirmResult(orderNo: id, ctx: ctx)
                logger?(.info, confirmed ? "✅ 出票成功，订单号 \(id)"
                                          : "⚠️ 已出票但确认接口未通过，订单号 \(id)", nil)
                return OrderResult(orderId: id, waitTime: 0, success: true,
                                   message: confirmed ? "出票成功" : "出票成功(未确认)", raw: id)
            }
            if !pending { break }
            lastPos = pos
            await onProgress?(.waiting(position: pos, ahead: ahead, seconds: wait))
            logger?(.info, "排队中 第 \(pos) 位（前 \(ahead) 人），\(wait)s 后重查", nil)
            try await Task.sleep(nanoseconds: UInt64(max(wait, 1)) * 1_000_000_000)
        }
        return OrderResult(orderId: nil, waitTime: 0, success: false,
                           message: "等待出票超时（队列第 \(lastPos) 位）", raw: "")
    }

    // MARK: 工具

    public static func dateString(_ d: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.timeZone = TimeZone(identifier: "Asia/Shanghai")
        return f.string(from: d)
    }

    /// getQueueCount 的 train_date 需 GMT 格式，
    /// 形如 "Sun Dec 07 2026 00:00:00 GMT+0800 (China Standard Time)"
    public static func gmtDate(_ d: Date = Date()) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "Asia/Shanghai")
        f.dateFormat = "EEE MMM dd yyyy HH:mm:ss 'GMT+0800 (China Standard Time)'"
        return f.string(from: d)
    }
}
