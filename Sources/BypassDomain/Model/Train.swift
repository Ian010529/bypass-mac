import Foundation

// MARK: - 车次查询结果

/// 席别枚举：与 12306 余票字段一一对应
public enum SeatType: String, CaseIterable, Identifiable, Codable {
    case swz = "swz_num"   // 商务座
    case tz  = "tz_num"    // 特等座
    case zy  = "zy_num"    // 一等座
    case ze  = "ze_num"    // 二等座
    case gr  = "gr_num"    // 软卧
    case rw  = "rw_num"    // 硬卧
    case yw  = "yw_num"    // 硬卧(学生)/预留
    case rz  = "rz_num"    // 软座
    case yz  = "yz_num"    // 硬座
    case wz  = "wz_num"    // 无座
    case qt  = "qt_num"    // 其他
    case gg  = "gg_num"    // 高级软卧
    case srrb = "srrb_num" // 动卧
    case yxyd = "yxyd_num" // 优选一等座

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .swz: return "商务座"
        case .tz: return "特等座"
        case .zy: return "一等座"
        case .ze: return "二等座"
        case .gr: return "软卧"
        case .rw: return "硬卧"
        case .yw: return "硬卧(学)"
        case .rz: return "软座"
        case .yz: return "硬座"
        case .wz: return "无座"
        case .qt: return "其他"
        case .gg: return "高级软卧"
        case .srrb: return "动卧"
        case .yxyd: return "优选一等座"
        }
    }

    /// 该席别是否值得参与抢票（无座通常不抢，可配置）
    public var isSeatLike: Bool { self != .wz && self != .qt }

    /// 席别序号（12306 下单用的 seatType 编码）
    public var ticketCode: String {
        switch self {
        case .swz: return "9"
        case .tz: return "P"
        case .zy: return "M"
        case .ze: return "O"
        case .gr: return "4"
        case .rw: return "3"
        case .yw: return "3"
        case .rz: return "2"
        case .yz: return "1"
        case .wz: return "1"
        case .qt: return "1"
        case .gg: return "6"
        case .srrb: return "F"
        case .yxyd: return "D"
        }
    }

    public var hasSeatPosition: Bool {
        switch self {
        case .ze, .zy, .swz, .srrb: return true
        default: return false
        }
    }
}

public struct SeatAvailability: Codable, Hashable {
    public var type: SeatType
    public var text: String          // "有" / "12" / "无" / "--"

    public var isAvailable: Bool {
        if text == "有" || text == "充足" { return true }
        if let n = Int(text) { return n > 0 }
        return false
    }

    public var count: Int? { Int(text) }

    /// 是否**无票但可候补**。
    ///
    /// 12306 余票接口不返回「候补」标记——实测 55 趟里所有席位列只有
    /// 数字 / "有" / "无" 三种取值，没有任何字段含「候补」二字。
    /// 原版界面的「候补」是客户端推导的：车厢存在（席别在可选列表里）
    /// 但当前无票，且车次本身可预订（canWebBuy == "Y"），即可提交候补。
    public func canWaitlist(trainCanBuy: Bool) -> Bool {
        guard trainCanBuy else { return false }
        guard type.isSeatLike else { return false }
        if isAvailable { return false }
        // "无" / "--" / "0" 都算无票
        return text == "无" || text == "--" || text == "0" || text.isEmpty
            || (Int(text) ?? 0) <= 0
    }


    public init(type: SeatType, text: String) {
        self.type = type
        self.text = text
    }}

public struct TrainResult: Identifiable, Codable, Hashable {
    public var secretStr: String
    public var trainCode: String        // G1
    public var trainNo: String          // 内部车次号
    public var fromTelecode: String
    public var toTelecode: String
    public var fromStation: String
    public var toStation: String
    public var startTime: String        // 07:00
    public var arriveTime: String
    public var duration: String         // 04:28
    public var canWebBuy: String        // "Y" / "N"
    public var trainDate: String
    public var fromStationNo: String
    public var toStationNo: String
    public var trainLocation: String
    public var useTime: String
    public var seats: [SeatAvailability]

    /// ForEach 身份键。
    /// 不能只用「车次+发车时刻」——同一趟车会以不同到达站多次出现
    /// （如汕尾→广州/广州东/广州南），真实数据里 110 趟中有 34 组重复，
    /// 重复 id 会让 SwiftUI 复用错视图，表现为列表出现不均匀的巨大空白。
    public var id: String {
        "\(trainCode)|\(startTime)|\(toTelecode)|\(arriveTime)|\(duration)"
    }

    public func seat(_ t: SeatType) -> SeatAvailability? { seats.first { $0.type == t } }

    public var availableSeats: [SeatAvailability] { seats.filter { $0.isAvailable } }

    /// 席别优惠信息串（submitOrderRequest 需要，原版来自余票行的第 39 字段）
    public var seatDiscountInfo: String = ""

    /// 抢到后的订单号（结果列表展示用）
    public var orderId: String = ""

    public var durationMinutes: Int {
        let p = duration.split(separator: ":")
        guard p.count >= 2, let h = Int(p[0]), let m = Int(p[1]) else { return .max }
        return h * 60 + m
    }


    public init(secretStr: String, trainCode: String, trainNo: String, fromTelecode: String, toTelecode: String, fromStation: String, toStation: String, startTime: String, arriveTime: String, duration: String, canWebBuy: String, trainDate: String, fromStationNo: String, toStationNo: String, trainLocation: String, useTime: String, seats: [SeatAvailability], seatDiscountInfo: String = "", orderId: String = "") {
        self.secretStr = secretStr
        self.trainCode = trainCode
        self.trainNo = trainNo
        self.fromTelecode = fromTelecode
        self.toTelecode = toTelecode
        self.fromStation = fromStation
        self.toStation = toStation
        self.startTime = startTime
        self.arriveTime = arriveTime
        self.duration = duration
        self.canWebBuy = canWebBuy
        self.trainDate = trainDate
        self.fromStationNo = fromStationNo
        self.toStationNo = toStationNo
        self.trainLocation = trainLocation
        self.useTime = useTime
        self.seats = seats
        self.seatDiscountInfo = seatDiscountInfo
        self.orderId = orderId
    }}

// MARK: - 查询条件
