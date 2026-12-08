import Foundation
import BypassNet
import BypassDomain

/// 候补购票（afterNate）。
///
/// 接口与参数依据 12306 官方前端 `queryLeftTicket_end_js.js`（scriptVersion 1.95066）：
///
///   afterNate/chechFace          POST secretList  —— 提交前校验
///   afterNate/submitOrderRequest POST secretList  —— 创建候补订单
///   afterNate/getSuccessRate     POST successSecret —— 查询候补成功率
///
/// `secretList` 的格式（逆向自 queryLeftTicket_end_js.js，已核对）：
///
///   页面上每个车次行的 hbid 属性是 11 段拼接：
///     train_date # from_telecode # to_telecode # train_no # seatPrefix
///     # from_station_no # from_station_name # to_station_no # to_station_name
///     # secretStr # station_train_code #
///
///   但 **secretList 不用整个 hbid**，而是：
///     hbid.split("#")[9] + "#" + seatTypeCode + "|"
///   即 `secretStr#席别代码|`，多个需求直接首尾相接（每项自带结尾竖线）。
///
/// 席别代码来自 seatTypeForHB：
///   SWZ→9  TZ→P  ZY→M  ZE→O  GG→D  GR→6  RW→4  SRRB→F  YW→3  RZ→2  YZ→1  WZ→1  QT→H
///
/// 说明：候补链路依赖登录态与实名核验，本实现以官方前端参数为准；
/// 最终字段与返回值需用真实账号实测校准（见 README「验证状态」）。
/// 候补提交结果
public struct HBResult {
    public var traceId: String = ""
    public var reserveNo: String = ""
    public var success: Bool = false
    public var message: String = ""

    public init(traceId: String = "", reserveNo: String = "", success: Bool = false, message: String = "") {
        self.traceId = traceId
        self.reserveNo = reserveNo
        self.success = success
        self.message = message
    }}

public final class WaitlistService {
    private let http: HttpSession
    public var logger: ((LogLevel, String, String?) -> Void)?

    public init(http: HttpSession) { self.http = http }

    // MARK: secretList 构造

    /// 席别 -> 前端页面列标识
    public static func seatPrefix(_ t: SeatType) -> String {
        switch t {
        case .swz: return "SWZ_"
        case .tz:  return "TZ_"
        case .zy:  return "ZY_"
        case .ze:  return "ZE_"
        case .gr:  return "GR_"
        case .rw:  return "RW_"
        case .yw:  return "YW_"
        case .rz:  return "RZ_"
        case .yz:  return "YZ_"
        case .wz:  return "WZ_"
        case .gg:  return "GG_"
        case .srrb: return "SRRB_"
        case .yxyd: return "YYD_"
        case .qt:  return "QT_"
        }
    }
    /// 席别 → 候补接口用的席别代码（seatTypeForHB 映射）
    public static func seatTypeCode(_ t: SeatType) -> String {
        switch t {
        case .swz:  return "9"
        case .tz:   return "P"
        case .zy:   return "M"
        case .ze:   return "O"
        case .gg:   return "D"
        case .gr:   return "6"
        case .rw:   return "4"
        case .srrb: return "F"
        case .yw:   return "3"
        case .rz:   return "2"
        case .yz:   return "1"
        case .wz:   return "1"
        case .qt:   return "H"
        case .yxyd: return "D"
        }
    }

    /// 一条候补需求：`secretStr#席别代码|`
    /// 多个需求直接拼接，因此调用方传入数组。
    public static func secretItem(train: TrainResult, seat: SeatType) -> String {
        "\(train.secretStr)#\(seatTypeCode(seat))|"
    }

    /// 多条候补需求拼成 secretList
    public static func secretList(_ items: [(TrainResult, SeatType)]) -> String {
        items.map { secretItem(train: $0.0, seat: $0.1) }.joined()
    }

    // MARK: 1. 校验

    /// 提交前校验（前端在点击候补时先调此接口）
    @discardableResult
    public func checkFace(train: TrainResult, seat: SeatType, date: String) async throws -> HttpResult {
        let item = Self.secretItem(train: train, seat: seat)
        let res = try await http.postForm(EP.hbCheckFace, ["secretList": item],
                                          referer: EP.base + "/otn/leftTicket/init")
        logger?(.info, "候补校验 \(train.trainCode) \(seat.displayName): \(summarize(res))", nil)
        guard res.bool("status") == true else {
            let msg = (res.dict?["messages"] as? [String])?.first ?? "候补校验未通过"
            // 实测：该席别仍有票时服务端返回「非法参数！」——这不是错误，
            // 而是「有票就别候补」。给出可理解的提示。
            if msg.contains("非法参数") {
                throw HttpError.unexpected("该席别还有票，无法候补（请直接购买）")
            }
            throw HttpError.unexpected(msg)
        }
        return res
    }

    // MARK: 2. 提交候补

    public func submit(train: TrainResult, seat: SeatType, date: String) async throws -> HttpResult {
        let item = Self.secretItem(train: train, seat: seat)
        let res = try await http.postForm(EP.hbSubmit, ["secretList": item],
                                          referer: EP.base + "/otn/leftTicket/init")
        logger?(.info, "候补提交 \(train.trainCode): \(summarize(res))", nil)
        guard res.bool("status") == true else {
            throw HttpError.unexpected(res.str("messages") ?? "候补提交失败")
        }
        return res
    }

    // MARK: 2.4 完整候补提交（照抓包 2026-12-07 实测流程）
    //
    //   #839 afterNate/passengerInitApi   (空 body)  → 获取乘客上限/可选截止时间
    //   #840 afterNate/getQueueNum        (空 body)  → 各车次当前排队人数
    //   #841 afterNate/querySuccessRate   plans=&realize_limit_time_diff=360&add_train_flag=Y&passenger_num=1
    //   #843 afterNate/confirmHB          见下
    //        passengerInfo=票种#姓名#证件类型#证件号#allEncStr#0;
    //        jzParam= hbTrain= lkParam= sessionId=
    //        sig= scene=nc_login encryptedData=
    //        if_receive_wseat=N
    //        realize_limit_time_diff=360   plans=
    //        tmp_train_date=20261212#       tmp_train_time=0024#
    //        add_train_flag=Y
    //        add_train_seat_type_code=4
    //   → {"data":{"trace_id":"...","flag":true,"isAsync":true}}
    //   随后 #898 afterNateOrder/queryQueue 轮询，拿到 reserve_no。

    /// passengerInfo 一段：票种#姓名#证件类型#证件号#allEncStr#0;
    public static func passengerItem(_ p: Passenger, purposeCode: String = "ADULT") -> String {
        let t = Passenger.ticketType(for: purposeCode)
        return "\(t)#\(p.name)#\(p.idTypeCode)#\(p.idNo)#\(p.allEncStr)#0;"
    }

    /// 提交候补订单。
    /// - Parameters:
    ///   - date: 乘车日期 yyyy-MM-dd
    ///   - startTime: 发车时间 HH:mm，用于 tmp_train_time
    ///   - seatTypeCode: 席别代码（1硬座 3硬卧 4软卧 O二等 9商务...）
    public func confirmHB(train: TrainResult, seat: SeatType, date: String,
                   startTime: String, passengers: [Passenger],
                   purposeCode: String = "ADULT",
                   realizeLimit: Int = 360) async throws -> HBResult {
        let info = passengers.map { Self.passengerItem($0, purposeCode: purposeCode) }.joined()
        let d8 = date.replacingOccurrences(of: "-", with: "")
        let hhmm = startTime.replacingOccurrences(of: ":", with: "")
        let seatCode = Self.seatTypeCode(seat)

        // 顺序严格照抓包 #843。Dictionary 无序会让每次请求体顺序不同，
        // 候补接口对顺序敏感（实测顺序不同会返回 flag=false）。
        let params: [(String, String)] = [
            ("passengerInfo", info),
            ("jzParam", ""),
            ("hbTrain", ""),
            ("lkParam", ""),
            ("sessionId", ""),
            ("sig", ""),
            ("scene", "nc_login"),
            ("encryptedData", ""),
            ("if_receive_wseat", "N"),
            ("realize_limit_time_diff", "\(realizeLimit)"),
            ("plans", ""),
            ("tmp_train_date", d8 + "#"),
            ("tmp_train_time", hhmm + "#"),
            ("add_train_flag", "Y"),
            ("add_train_seat_type_code", seatCode)
        ]

        let res = try await http.postFormOrdered(EP.hbConfirm, params,
                                                referer: EP.base + "/otn/leftTicket/init")
        guard let data = res.obj("data") else {
            throw HttpError.unexpected("confirmHB 无 data: \(res.text.prefix(200))")
        }
        guard data.looseBool("flag") == true else {
            let m = (res.dict?["messages"] as? [String])?.first ?? "候补提交失败"
            throw HttpError.unexpected(m)
        }
        let traceId = (data["trace_id"] as? String) ?? ""
        logger?(.info, "confirmHB 提交成功 trace=\(traceId.prefix(20))…", nil)
        return HBResult(traceId: traceId, reserveNo: "", success: true, message: "已提交候补")
    }

    /// 查询候补结果，拿到 reserve_no（候补单号）。
    ///
    /// 浏览器在轮询 queryQueue 之前会先打开 afterNateOrder/init 页，
    /// 服务端据此下发 JSESSIONID 等上下文。少了这一步 queryQueue 会返回空。
    public func queryReserve(traceId: String = "") async throws -> HBResult {
        _ = try? await http.get(EP.hbOrderInit,
                                referer: EP.base + "/otn/leftTicket/init")
        let res = try await http.postForm(EP.hbOrderQueryQueue,
                                          traceId.isEmpty ? [:] : ["trace_id": traceId],
                                          referer: EP.base + "/otn/afterNateOrder/init")
        guard let data = res.obj("data") else {
            return HBResult(traceId: traceId, reserveNo: "", success: false, message: "查询无数据")
        }
        guard let order = data["order"] as? [String: Any] else {
            return HBResult(traceId: traceId, reserveNo: "", success: false, message: "尚无候补单")
        }

        // 抓包 #898 实测结构（data.order）：
        //   reserve_no        EF0101081070052001
        //   status_code       01
        //   rate              "30"                 ← 候补成功率
        //   realize_limit_time 2026-12-12 17:59:00 ← 截止兑现时间
        //   needs[]           { from_station_name, seat_type, board_train_code,
        //                       status_code, ticket_num, ... }
        let no = (order["reserve_no"] as? String) ?? ""
        let statusCode = (order["status_code"] as? String) ?? ""
        let rate = (order["rate"] as? String) ?? ""
        let deadline = (order["realize_limit_time"] as? String) ?? ""

        // 候补车次明细
        var trains: [String] = []
        if let needs = order["needs"] as? [[String: Any]] {
            for n in needs {
                let code = (n["board_train_code"] as? String) ?? ""
                let from = (n["from_station_name"] as? String) ?? ""
                let seat = (n["seat_type"] as? String) ?? ""
                let num = (n["ticket_num"] as? String) ?? ""
                if !code.isEmpty {
                    trains.append("\(code) \(from) 席别\(seat) 余票\(num.isEmpty ? "-" : num)")
                }
            }
        }

        var detail = "候补单 \(no)"
        if !rate.isEmpty { detail += "，成功率 \(rate)%" }
        if !deadline.isEmpty { detail += "，截止 \(deadline)" }
        logger?(.info, "候补单 \(no) status=\(statusCode) \(trains.isEmpty ? "" : trains.joined(separator: " / "))", nil)

        return HBResult(traceId: traceId, reserveNo: no,
                        success: !no.isEmpty, message: detail)
    }

    /// 候补订单列表。
    ///
    /// 抓包只覆盖到 `afterNateOrder/queryQueue`（单条，data.order）。
    /// 这里做兼容：若服务端返回 orders[] 数组则逐条解析，
    /// 否则把 data.order 当作唯一一条。
    public func listReserveOrders() async -> [WaitlistOrder] {
        _ = try? await http.get(EP.hbOrderInit,
                                referer: EP.base + "/otn/leftTicket/init")
        guard let res = try? await http.postForm(EP.hbOrderQueryQueue, [:],
                                                 referer: EP.base + "/otn/afterNateOrder/init"),
              let d = res.obj("data") else { return [] }

        var raws: [[String: Any]] = []
        if let arr = d["orders"] as? [[String: Any]] {
            raws = arr
        } else if let one = d["order"] as? [String: Any] {
            raws = [one]
        }
        let orders = raws.compactMap(Self.parseReserveOrder)
        if !orders.isEmpty {
            logger?(.info, "候补订单 \(orders.count) 条", nil)
        }
        return orders
    }

    /// 解析单条候补订单（字段取自抓包 #898 的实测结构）
    public static func parseReserveOrder(_ d: [String: Any]) -> WaitlistOrder? {
        func str(_ k: String) -> String {
            if let v = d[k] as? String { return v }
            if let v = d[k] as? Int { return String(v) }
            return ""
        }
        let no = str("reserve_no")
        let trace = str("trace_id")
        // 既没单号也没 trace 的，是空壳记录
        guard !no.isEmpty || !trace.isEmpty else { return nil }

        var trains: [WaitlistTrain] = []
        if let arr = d["needs"] as? [[String: Any]] {
            trains = arr.compactMap { n -> WaitlistTrain? in
                func s(_ k: String) -> String {
                    if let v = n[k] as? String { return v }
                    if let v = n[k] as? Int { return String(v) }
                    return ""
                }
                let code = s("board_train_code")
                guard !code.isEmpty else { return nil }
                return WaitlistTrain(
                    trainCode: code,
                    trainNo: s("train_no"),
                    fromStation: s("from_station_name"),
                    toStation: s("to_station_name"),
                    seatName: s("seat_name"),
                    seatType: s("seat_type"),
                    startTime: s("start_time"),
                    arriveTime: s("arrive_time"),
                    trainDate: s("train_date"),
                    trainDateStr: s("train_date_str"),
                    price: s("batch_ticket_price"),
                    ticketNum: s("ticket_num"),
                    statusCode: s("status_code"),
                    statusName: s("status_name"))
            }
        }

        var pax: [WaitlistPassenger] = []
        if let arr = d["passengers"] as? [[String: Any]] {
            pax = arr.compactMap { p -> WaitlistPassenger? in
                func s(_ k: String) -> String { (p[k] as? String) ?? "" }
                let name = s("passenger_name")
                guard !name.isEmpty else { return nil }
                return WaitlistPassenger(
                    name: name,
                    idNo: s("passenger_id_no"),
                    ticketType: s("ticket_type"),
                    ticketTypeCode: s("ticket_type_code"))
            }
        }

        return WaitlistOrder(
            reserveNo: no,
            statusCode: str("status_code"),
            statusName: str("status_name"),
            rate: str("rate"),
            realizeLimitTime: str("realize_limit_time"),
            prepayAmount: str("prepay_amount"),
            reserveTime: str("reserve_time"),
            traceId: trace,
            trains: trains,
            passengers: pax)
    }

    /// 候补成功率查询（提交前展示）
    public func successRate(passengerNum: Int, realizeLimit: Int = 360) async throws -> String? {
        let res = try await http.postFormOrdered(EP.hbQuerySuccessRate, [
            ("plans", ""),
            ("realize_limit_time_diff", "\(realizeLimit)"),
            ("add_train_flag", "Y"),
            ("passenger_num", "\(passengerNum)")
        ], referer: EP.base + "/otn/leftTicket/init")
        let r = res.obj("data")?["result"] as? String
        if let r { logger?(.info, "候补成功率 \(r)%", nil) }
        return r
    }

    /// 候补乘客初始化：服务端返回该账号可候补的乘客上限与截止时间。
    /// 抓包 #839，空 body。
    @discardableResult
    public func passengerInit() async throws -> HttpResult {
        let res = try await http.postForm(EP.hbPassengerInit, [:],
                                          referer: EP.base + "/otn/leftTicket/init")
        if let d = res.obj("data") {
            let keys = d.keys.sorted().joined(separator: ",")
            logger?(.info, "候补乘客初始化 ok keys=\(keys)", nil)
        }
        return res
    }

    /// 候补支付初始化：返回支付跳转地址。
    /// 抓包 #899，提交候补单之后才会调用。
    public func payOrderInit(reserveNo: String) async throws -> String? {
        let res = try await http.postForm(EP.hbPayOrderInit,
                                          ["reserve_no": reserveNo],
                                          referer: EP.base + "/otn/afterNateOrder/init")
        guard let d = res.obj("data") else { return nil }
        let url = (d["pay_url"] as? String) ?? (d["url"] as? String)
        logger?(.info, "候补支付地址 \(url ?? "无")", nil)
        return url
    }

    /// 候补排队人数
    public func queueInfo() async throws -> [(code: String, level: String, info: String)] {
        let res = try await http.postForm(EP.hbQueueNum, [:],
                                          referer: EP.base + "/otn/leftTicket/init")
        guard let data = res.obj("data"),
              let arr = data["queueNum"] as? [[String: Any]] else { return [] }
        return arr.map {
            (( $0["station_train_code"] as? String) ?? "",
             ($0["queue_level"] as? String) ?? "",
             ($0["queue_info"] as? String) ?? "")
        }
    }

    // MARK: 2.5 候补排队人数

    /// 查询某条候补需求的当前排队人数（只读，不产生订单）
    public func queueNum(train: TrainResult, seat: SeatType) async throws -> String? {
        let item = Self.secretItem(train: train, seat: seat)
        let res = try await http.postForm(EP.hbQueueNum, ["secretList": item],
                                          referer: EP.base + "/otn/leftTicket/init")
        guard let data = res.obj("data") else { return nil }
        let n = (data["count"] as? String) ?? (data["queueNum"] as? String)
        logger?(.info, "候补排队 \(train.trainCode) \(seat.displayName): \(n ?? "无")", nil)
        return n
    }

    // MARK: 3. 成功率

    /// successSecret 即提交后返回的候补凭证
    public func successRate(secret: String) async throws -> (rate: Double?, text: String) {
        let res = try await http.postForm(EP.hbSuccessRate, ["successSecret": secret],
                                          referer: EP.base + "/otn/leftTicket/init")
        guard let data = res.obj("data") else { return (nil, "无数据") }
        if let flag = data["flag"] as? [String], let first = flag.first {
            let rate = Double(first)
            return (rate, rate.map { "候补成功率 \(Int($0 * 100))%" } ?? first)
        }
        return (nil, "无数据")
    }

    /// 一步到位：校验 + 提交
    public func placeWaitlist(train: TrainResult, seat: SeatType, date: String) async throws -> HttpResult {
        try await checkFace(train: train, seat: seat, date: date)
        return try await submit(train: train, seat: seat, date: date)
    }

    private func summarize(_ r: HttpResult) -> String {
        if let d = r.dict {
            let keys = d.keys.sorted().prefix(5).joined(separator: ",")
            return "status=\(d["status"] ?? "?") keys=\(keys)"
        }
        return String(r.text.prefix(80))
    }
}
