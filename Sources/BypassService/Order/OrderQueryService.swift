import Foundation
import BypassNet
import BypassDomain

/// 一条订单记录（列表展示用）
public struct OrderRecord: Identifiable, Codable, Hashable {
    public var id: String { orderId.isEmpty ? "\(trainDate)-\(trainCode)-\(fromStation)-\(toStation)" : orderId }

    public var orderId: String = ""
    public var trainDate: String = ""
    public var trainCode: String = ""
    public var fromStation: String = ""
    public var toStation: String = ""
    public var startTime: String = ""
    public var arriveTime: String = ""
    public var seatTypeName: String = ""
    public var passengerNames: String = ""
    public var ticketPrice: String = ""

    /// 未完成（待支付）订单
    public var isPendingPay: Bool = false
    /// 订单日期（下单时间）
    public var orderDate: String = ""

    public var display: String {
        "\(trainCode) \(fromStation)→\(toStation) \(trainDate)"
    }

    public init(orderId: String = "", trainDate: String = "", trainCode: String = "", fromStation: String = "", toStation: String = "", startTime: String = "", arriveTime: String = "", seatTypeName: String = "", passengerNames: String = "", ticketPrice: String = "", isPendingPay: Bool = false, orderDate: String = "") {
        self.orderId = orderId
        self.trainDate = trainDate
        self.trainCode = trainCode
        self.fromStation = fromStation
        self.toStation = toStation
        self.startTime = startTime
        self.arriveTime = arriveTime
        self.seatTypeName = seatTypeName
        self.passengerNames = passengerNames
        self.ticketPrice = ticketPrice
        self.isPendingPay = isPendingPay
        self.orderDate = orderDate
    }}

/// 订单查询。
///
/// 抓包实测（2026-12-07）：
///
///   POST /otn/queryOrder/queryMyOrderNoComplete
///     body: 空
///     → {"status":true,...,"data":{...}}   有未完成订单
///     → {"status":true,"messages":[],...}  无（**没有 data 字段**）
///
///   POST /otn/queryOrder/queryMyOrder
///     come_from_flag=my_order
///     pageIndex=0
///     pageSize=8
///     query_where=G
///     queryStartDate=2026-11-08
///     queryEndDate=2026-12-07
///     queryType=1
///     sequeue_train_name=
///     → {"data":{"OrderDTODataList":[...],"order_total_number":"..."}}
public final class OrderQueryService {
    private let http: HttpSession
    public var logger: ((LogLevel, String, String?) -> Void)?

    public init(http: HttpSession) { self.http = http }

    /// 查询未完成订单。
    ///
    /// 抢票前必须调用：12306 对同一乘车人只允许一个未完成订单，
    /// 存在未完成订单时后续占座会全部失败。
    public func hasNoComplete() async -> Bool {
        do {
            let r = try await http.postForm(
                EP.queryMyOrderNoComplete, [:],
                referer: EP.base + "/otn/queryOrder/queryMyOrderNoComplete")
            // 无未完成订单时响应里没有 data
            guard let data = r.obj("data") else { return false }
            if let list = data["orderDTODataList"] as? [[String: Any]], !list.isEmpty {
                return true
            }
            if let str = data["orderDTODataList"] as? String, !str.isEmpty {
                return true
            }
            // 有些版本直接给 orderId
            if let oid = data["orderId"] as? String, !oid.isEmpty { return true }
            return false
        } catch {
            logger?(.warn, "查询未完成订单失败：\(error.localizedDescription)", nil)
            return false
        }
    }
    /// 查询未完成订单的详情（用于展示「去支付」）
    public func noCompleteOrders() async -> [OrderRecord] {
        do {
            let r = try await http.postForm(
                EP.queryMyOrderNoComplete, [:],
                referer: EP.base + "/otn/queryOrder/queryMyOrderNoComplete")
            guard let data = r.obj("data") else { return [] }
            var rows: [[String: Any]] = []
            if let l = data["orderDTODataList"] as? [[String: Any]] { rows = l }
            else if let one = data["orderDTO"] as? [String: Any] { rows = [one] }
            return rows.map { parse($0, pending: true) }
        } catch {
            return []
        }
    }

    /// 查询历史订单。
    public func queryOrders(pageIndex: Int = 0, pageSize: Int = 8,
                     startDate: Date? = nil, endDate: Date? = nil,
                     queryWhere: String = "G") async -> [OrderRecord] {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        df.timeZone = TimeZone(identifier: "Asia/Shanghai")
        let end = endDate ?? Date()
        let start = startDate ?? Calendar.current.date(byAdding: .day, value: -30, to: end)!

        // 参数顺序照抓包
        let params: [(String, String)] = [
            ("come_from_flag", "my_order"),
            ("pageIndex", "\(pageIndex)"),
            ("pageSize", "\(pageSize)"),
            ("query_where", queryWhere),
            ("queryStartDate", df.string(from: start)),
            ("queryEndDate", df.string(from: end)),
            ("queryType", "1"),
            ("sequeue_train_name", "")
        ]
        do {
            let r = try await http.postFormOrdered(
                EP.queryMyOrder, params,
                referer: EP.base + "/otn/queryOrder/queryMyOrder")
            guard let data = r.obj("data") else { return [] }
            let list = (data["OrderDTODataList"] as? [[String: Any]]) ?? []
            logger?(.info, "查到 \(list.count) 条历史订单", nil)
            return list.map { parse($0, pending: false) }
        } catch {
            logger?(.error, "查询订单失败：\(error.localizedDescription)", nil)
            return []
        }
    }

    /// 测试用：直接解析一条 DTO
    public static func parseForTest(_ d: [String: Any], pending: Bool) -> OrderRecord {
        OrderQueryService(http: HttpSession()).parse(d, pending: pending)
    }

    /// 解析 OrderDTO。字段名在不同版本略有差异，做兼容取值。
    private func parse(_ d: [String: Any], pending: Bool) -> OrderRecord {
        func s(_ keys: String...) -> String {
            for k in keys {
                if let v = d[k] as? String, !v.isEmpty { return v }
            }
            return ""
        }
        // 乘客名单可能是数组
        var names = s("passengerNames", "passenger_name")
        if names.isEmpty, let arr = d["passengers"] as? [[String: Any]] {
            names = arr.compactMap { $0["passenger_name"] as? String }.joined(separator: "、")
        }

        var o = OrderRecord()
        o.orderId       = s("orderId", "order_id", "sequence_no")
        o.trainDate     = s("train_date", "start_train_date", "trainDate")
        o.trainCode     = s("station_train_code", "train_code", "trainCode")
        o.fromStation   = s("from_station_name", "from_station", "start_station_name")
        o.toStation     = s("to_station_name", "to_station", "end_station_name")
        o.startTime     = s("start_time", "startTime")
        o.arriveTime    = s("arrive_time", "arriveTime")
        o.seatTypeName  = s("seat_type_name", "seatTypeName", "seat_class_name")
        o.passengerNames = names
        o.ticketPrice   = s("ticket_price", "ticketPrice", "total_price")
        o.orderDate     = s("order_date", "orderDate")
        o.isPendingPay  = pending
        return o
    }
}
