import Foundation
import BypassNet
import BypassDomain

/// 辅助查询：票价、经停站。
///
/// 参数依据 12306 官方前端 `queryLeftTicket_end_js.js`：
///   leftTicket/queryTicketPrice  train_no, from_station_no, to_station_no,
///                                seat_types, train_date
///   czxx/queryByTrainNo          (车次经停) —— 见 queryStops
public final class ExtraInfoService {
    private let http: HttpSession
    public var logger: ((LogLevel, String, String?) -> Void)?

    public init(http: HttpSession) { self.http = http }

    // MARK: 票价

    /// 返回 [席别名: 票价字符串]。
    /// 12306 返回的 data 里键形如 "O9" / "M9"…前缀是席别代码，后缀是票种。
    public func prices(train: TrainResult, date: String) async throws -> [String: String] {
        let seatTypes = train.seats
            .filter { $0.type.isSeatLike }
            .map { priceSeatCode($0.type) }
            .joined()

        let res = try await http.get(EP.ticketPrice, params: [
            "train_no": train.trainNo,
            "from_station_no": train.fromStationNo,
            "to_station_no": train.toStationNo,
            "seat_types": seatTypes,
            "train_date": date
        ], referer: EP.base + "/otn/leftTicket/init")

        guard let data = res.obj("data") else {
            logger?(.warn, "票价无数据: \(res.text.prefix(120))", nil)
            return [:]
        }
        var out: [String: String] = [:]
        for (k, v) in data {
            guard k != "OT", k != "train_no" else { continue }
            guard let s = v as? String, !s.isEmpty, s != "0" else { continue }
            let name = LocalizedSeatName.of(prefix: String(k.prefix(1)))
            out[name.isEmpty ? k : name] = s
        }
        return out
    }
    /// queryTicketPrice 用的席别代码（与下单的 ticketCode 不完全一致：动卧/优选另计）
    private func priceSeatCode(_ t: SeatType) -> String {
        switch t {
        case .swz: return "9"
        case .tz:  return "P"
        case .zy:  return "M"
        case .ze:  return "O"
        case .gr:  return "6"
        case .rw:  return "4"
        case .yw:  return "3"
        case .rz:  return "2"
        case .yz:  return "1"
        case .wz:  return "1"
        case .gg:  return "6"
        case .srrb: return "F"
        case .yxyd: return "D"
        case .qt:  return "1"
        }
    }

    // MARK: 经停站

    public struct Stop {
        var stationNo: String
        var stationName: String
        var arrive: String
        var leave: String
        var stay: String
        var isStart: Bool
        var isEnd: Bool
    }

    /// 查询车次经停站。前端调用 czxx/queryByTrainNo?train_no=&from_station_telecode=&to_station_telecode=&depart_date=
    public func stops(train: TrainResult, date: String) async throws -> [Stop] {
        let res = try await http.get(EP.trainStops, params: [
            "train_no": train.trainNo,
            "from_station_telecode": train.fromTelecode,
            "to_station_telecode": train.toTelecode,
            "depart_date": date
        ], referer: EP.base + "/otn/leftTicket/init")

        guard let dict = res.dict, let data = dict["data"] as? [[String: Any]] else {
            logger?(.warn, "经停站无数据: \(res.text.prefix(120))", nil)
            return []
        }
        return data.compactMap { d in
            guard let name = d["station_name"] as? String else { return nil }
            return Stop(
                stationNo: (d["station_no"] as? String) ?? "",
                stationName: name,
                arrive: (d["arrive_time"] as? String) ?? "",
                leave: (d["start_time"] as? String) ?? "",
                stay: (d["stopover_time"] as? String) ?? "",
                isStart: d.looseBool("isEnabled") ?? false,
                isEnd: (d["end_station_name"] as? String) == name
            )
        }
    }
}

/// queryTicketPrice 返回的键前缀 → 中文席别名
public enum LocalizedSeatName {
    public static func of(prefix: String) -> String {
        switch prefix {
        case "9": return "商务座"
        case "P": return "特等座"
        case "M": return "一等座"
        case "O": return "二等座"
        case "6": return "高级软卧"
        case "4": return "软卧"
        case "3": return "硬卧"
        case "2": return "软座"
        case "1": return "硬座"
        case "W": return "无座"
        case "F": return "动卧"
        case "D": return "优选一等座"
        case "J": return "动卧"
        case "I": return "软卧"
        default:  return ""
        }
    }
}
