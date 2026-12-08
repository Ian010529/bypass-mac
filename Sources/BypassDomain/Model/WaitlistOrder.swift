import Foundation

/// 候补订单。
///
/// 来源：`/otn/afterNateOrder/queryQueue`（抓包 #898 实测完整结构）。
/// 12306 这份数据里带的信息相当全：
///   reserve_no            EF0101081070052001
///   status_code / _name   01 / 待支付
///   rate                  30          候补成功率(%)
///   realize_limit_time    2026-12-12 17:59:00   截止兑现
///   prepay_amount         497.5       预付金额
///   needs[]               候补车次明细
///   passengers[]          乘车人
public struct WaitlistOrder: Identifiable, Codable, Hashable {
    public var reserveNo: String
    public var statusCode: String
    public var statusName: String
    /// 成功率，原样字符串（"30" = 30%）
    public var rate: String
    /// 截止兑现时间，服务端给的是 "yyyy-MM-dd HH:mm:ss"
    public var realizeLimitTime: String
    /// 预付金额字符串（"497.5"）
    public var prepayAmount: String
    /// 下单日期 "2026-12-07"
    public var reserveTime: String
    public var traceId: String
    public var trains: [WaitlistTrain]
    public var passengers: [WaitlistPassenger]

    public var id: String { reserveNo.isEmpty ? traceId : reserveNo }

    /// 是否可以支付（status_code 01 = 待支付）
    public var awaitingPayment: Bool { statusCode == "01" }

    public init(reserveNo: String = "", statusCode: String = "",
                statusName: String = "", rate: String = "",
                realizeLimitTime: String = "", prepayAmount: String = "",
                reserveTime: String = "", traceId: String = "",
                trains: [WaitlistTrain] = [],
                passengers: [WaitlistPassenger] = []) {
        self.reserveNo = reserveNo
        self.statusCode = statusCode
        self.statusName = statusName
        self.rate = rate
        self.realizeLimitTime = realizeLimitTime
        self.prepayAmount = prepayAmount
        self.reserveTime = reserveTime
        self.traceId = traceId
        self.trains = trains
        self.passengers = passengers
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        reserveNo = c.tolerant(.reserveNo, "")
        statusCode = c.tolerant(.statusCode, "")
        statusName = c.tolerant(.statusName, "")
        rate = c.tolerant(.rate, "")
        realizeLimitTime = c.tolerant(.realizeLimitTime, "")
        prepayAmount = c.tolerant(.prepayAmount, "")
        reserveTime = c.tolerant(.reserveTime, "")
        traceId = c.tolerant(.traceId, "")
        trains = c.tolerant(.trains, [])
        passengers = c.tolerant(.passengers, [])
    }
}

/// 候补订单里的一条车次需求（对应服务端 needs[]）
public struct WaitlistTrain: Codable, Hashable, Identifiable {
    public var trainCode: String       // board_train_code: Z281
    public var trainNo: String         // train_no
    public var fromStation: String
    public var toStation: String
    public var seatName: String        // 软卧
    public var seatType: String        // "4"
    public var startTime: String       // 19:10
    public var arriveTime: String      // 08:44
    public var trainDate: String       // 2026-12-12
    public var trainDateStr: String    // 2026年12月12日
    public var price: String           // batch_ticket_price
    public var ticketNum: String       // 兑现后余票，空表示尚未兑现
    public var statusCode: String
    public var statusName: String

    public var id: String { "\(trainCode)-\(trainDate)-\(seatType)" }

    public init(trainCode: String = "", trainNo: String = "",
                fromStation: String = "", toStation: String = "",
                seatName: String = "", seatType: String = "",
                startTime: String = "", arriveTime: String = "",
                trainDate: String = "", trainDateStr: String = "",
                price: String = "", ticketNum: String = "",
                statusCode: String = "", statusName: String = "") {
        self.trainCode = trainCode
        self.trainNo = trainNo
        self.fromStation = fromStation
        self.toStation = toStation
        self.seatName = seatName
        self.seatType = seatType
        self.startTime = startTime
        self.arriveTime = arriveTime
        self.trainDate = trainDate
        self.trainDateStr = trainDateStr
        self.price = price
        self.ticketNum = ticketNum
        self.statusCode = statusCode
        self.statusName = statusName
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        trainCode = c.tolerant(.trainCode, "")
        trainNo = c.tolerant(.trainNo, "")
        fromStation = c.tolerant(.fromStation, "")
        toStation = c.tolerant(.toStation, "")
        seatName = c.tolerant(.seatName, "")
        seatType = c.tolerant(.seatType, "")
        startTime = c.tolerant(.startTime, "")
        arriveTime = c.tolerant(.arriveTime, "")
        trainDate = c.tolerant(.trainDate, "")
        trainDateStr = c.tolerant(.trainDateStr, "")
        price = c.tolerant(.price, "")
        ticketNum = c.tolerant(.ticketNum, "")
        statusCode = c.tolerant(.statusCode, "")
        statusName = c.tolerant(.statusName, "")
    }
}

/// 候补订单里的乘车人（对应 passengers[]）
public struct WaitlistPassenger: Codable, Hashable, Identifiable {
    public var name: String
    public var idNo: String
    public var ticketType: String      // 成人票
    public var ticketTypeCode: String  // "1"

    public var id: String { "\(name)-\(idNo)" }

    public init(name: String = "", idNo: String = "",
                ticketType: String = "", ticketTypeCode: String = "") {
        self.name = name
        self.idNo = idNo
        self.ticketType = ticketType
        self.ticketTypeCode = ticketTypeCode
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = c.tolerant(.name, "")
        idNo = c.tolerant(.idNo, "")
        ticketType = c.tolerant(.ticketType, "")
        ticketTypeCode = c.tolerant(.ticketTypeCode, "")
    }
}
