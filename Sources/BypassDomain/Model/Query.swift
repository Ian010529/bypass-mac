import Foundation

// MARK: - 查询条件

public struct QueryCondition: Codable, Hashable {
    /// 乘车日。
    ///
    /// 默认值必须按**上海时区**算：`dateString` 用 Asia/Shanghai 格式化，
    /// 若默认值用系统时区取当天零点，在 UTC-8 的机器上算出来的「明天」
    /// 可能正好是上海时间的今天，导致默认查到当天甚至过期车次。
    public var date: Date = QueryCondition.defaultRideDate()
    public var fromStation: Station?
    public var toStation: Station?
    public var purposeCode: String = "ADULT"          // ADULT / 0X00 学生票

    /// 是否包含同城其它站。
    ///
    /// 12306 的语义是「按城市查询」：查北京(BJP)→上海(SHH) 会返回
    /// 北京南/北京丰台/上海虹桥 的车次。若按站名精确过滤，54 趟里
    /// 只会剩下 5 趟，46 趟北京南高铁全部消失（实测踩过这个坑）。
    ///
    /// 所以默认**含同城站**，用 station_name.js 的城市字段判定；
    /// 关掉则严格只保留所选站本身。
    public var includeSameCityStations: Bool = true

    // 筛选
    public var trainPrefixes: Set<String> = []        // 车次首字母过滤: G/D/Z/T/K...
    public var departAfter: String = ""               // HH:mm
    public var departBefore: String = ""
    public var arriveAfter: String = ""
    public var arriveBefore: String = ""
    public var minDuration: Int = 0
    public var maxDuration: Int = 0                   // 0 = 不限
    public var seatFilter: Set<SeatType> = []         // 空 = 不限
    public var onlyCanBuy: Bool = true

    public var dateString: String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.timeZone = QueryCondition.railTimeZone
        f.locale = Locale(identifier: "en_US_POSIX")
        return f.string(from: date)
    }

    /// 简单校验
    public var isValid: Bool {
        guard let f = fromStation, let t = toStation else { return false }
        return f.telecode != t.telecode
    }

    /// 12306 的时区基准
    public static let railTimeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current

    private static var railCalendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = railTimeZone
        return c
    }

    /// 上海时区的「明天零点」
    public static func defaultRideDate() -> Date {
        let cal = railCalendar
        let today = cal.startOfDay(for: Date())
        return cal.date(byAdding: .day, value: 1, to: today) ?? Date()
    }

    /// 上海时区的今天零点
    public static func todayStart() -> Date {
        railCalendar.startOfDay(for: Date())
    }

    /// 距乘车日还有几天（0 = 今天，负数 = 已过期）
    public var daysFromToday: Int {
        let cal = QueryCondition.railCalendar
        let a = cal.startOfDay(for: date)
        let b = cal.startOfDay(for: Date())
        return cal.dateComponents([.day], from: b, to: a).day ?? 0
    }

    public var isPast: Bool { daysFromToday < 0 }


    public init(date: Date = Calendar.current.startOfDay(for: Date().addingTimeInterval(86400)), fromStation: Station? = nil, toStation: Station? = nil, purposeCode: String = "ADULT", includeSameCityStations: Bool = true, trainPrefixes: Set<String> = [], departAfter: String = "", departBefore: String = "", arriveAfter: String = "", arriveBefore: String = "", minDuration: Int = 0, maxDuration: Int = 0, seatFilter: Set<SeatType> = [], onlyCanBuy: Bool = true) {
        self.date = date
        self.fromStation = fromStation
        self.toStation = toStation
        self.purposeCode = purposeCode
        self.includeSameCityStations = includeSameCityStations
        self.trainPrefixes = trainPrefixes
        self.departAfter = departAfter
        self.departBefore = departBefore
        self.arriveAfter = arriveAfter
        self.arriveBefore = arriveBefore
        self.minDuration = minDuration
        self.maxDuration = maxDuration
        self.seatFilter = seatFilter
        self.onlyCanBuy = onlyCanBuy
    }}

// MARK: - 乘客
