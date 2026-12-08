import Foundation

/// 车站起售时间。
///
/// 来源：12306 的 `/otn/index12306/queryAllCacheSaleTime`
/// （抓包 #47 / #1307，3202 个车站，638KB JSON）。
/// 每个车站每天有一个固定的放票时刻，例如：
///   北京西 08:00   北京 10:00   北京南 12:45
///   上海虹桥 13:45  上海 14:45   汕尾 14:00
///
/// 用途：
///   1. 界面显示「这趟车几点放票」
///   2. 定时抢票直接填入起售时刻，不用用户自己查
public struct SaleTime: Codable, Hashable, Identifiable {
    public var stationName: String
    public var telecode: String
    /// 原始 "HHmm"，如 "1245"
    public var rawTime: String
    /// 生效区间（12306 偶尔临时调整）
    public var startDate: String
    public var stopDate: String

    public var id: String { telecode }

    /// "12:45"
    public var hhmm: String {
        guard rawTime.count == 4 else { return rawTime }
        let h = rawTime.prefix(2)
        let m = rawTime.suffix(2)
        return "\(h):\(m)"
    }

    /// "12:45:00"，可直接喂给 ScheduleTimer
    public var hhmmss: String { hhmm + ":00" }

    /// 今天/指定日期的起售时刻（上海时区）
    public func fireDate(on day: Date) -> Date? {
        guard rawTime.count == 4,
              let h = Int(rawTime.prefix(2)),
              let m = Int(rawTime.suffix(2)) else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = QueryCondition.railTimeZone
        var comp = cal.dateComponents([.year, .month, .day], from: day)
        comp.hour = h
        comp.minute = m
        comp.second = 0
        return cal.date(from: comp)
    }

    /// 今天这个起售时刻是否已经过了
    public func hasPassedToday() -> Bool {
        guard let fire = fireDate(on: Date()) else { return false }
        return fire < Date()
    }

    /// 距下一次起售还有多久（今天已过则算明天）
    public func nextFireDate() -> Date? {
        guard let today = fireDate(on: Date()) else { return nil }
        if today > Date() { return today }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = QueryCondition.railTimeZone
        guard let tomorrow = cal.date(byAdding: .day, value: 1, to: Date()) else { return nil }
        return fireDate(on: tomorrow)
    }

    public init(stationName: String, telecode: String, rawTime: String,
                startDate: String = "", stopDate: String = "") {
        self.stationName = stationName
        self.telecode = telecode
        self.rawTime = rawTime
        self.startDate = startDate
        self.stopDate = stopDate
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        stationName = c.tolerant(.stationName, "")
        telecode = c.tolerant(.telecode, "")
        rawTime = c.tolerant(.rawTime, "")
        startDate = c.tolerant(.startDate, "")
        stopDate = c.tolerant(.stopDate, "")
    }
}
