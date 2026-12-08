import Foundation
import BypassDomain
import BypassNet

/// 车站起售时间（放票时刻）查询。
///
/// 数据来自 `/otn/index12306/queryAllCacheSaleTime`：一次返回全部 3202 个
/// 车站，约 638KB。因此**必须缓存**——起售时间是铁路调图级别才变的，
/// 按天缓存完全够用，没必要每次查询都拉。
public final class SaleTimeService {

    public var logger: ((LogLevel, String, String?) -> Void)?

    private let http: HttpSession
    private let store: Store
    private let lock = NSLock()

    /// telecode → SaleTime
    private var byCode: [String: SaleTime] = [:]
    private var loadedAt: Date?
    private var loading = false

    /// 缓存有效期：起售时间极少变动，一天足够
    private let ttl: TimeInterval = 24 * 3600

    private var cacheURL: URL {
        store.supportDir.appendingPathComponent("sale_times.json")
    }

    public init(http: HttpSession, store: Store = .shared) {
        self.http = http
        self.store = store
    }

    public var isLoaded: Bool { !byCode.isEmpty }

    /// 只读查询；没加载时返回 nil，不会触发网络请求
    public func saleTime(telecode: String) -> SaleTime? {
        lock.lock(); defer { lock.unlock() }
        return byCode[telecode.uppercased()]
    }

    public func saleTime(station name: String) -> SaleTime? {
        guard let s = StationStore.shared.station(name: name) else { return nil }
        return saleTime(telecode: s.telecode)
    }

    /// 当前用的是不是活跃数据（在生效区间内）
    public func isActive(_ t: SaleTime, on day: Date = Date()) -> Bool {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd"
        f.timeZone = QueryCondition.railTimeZone
        let d = f.string(from: day)
        if !t.startDate.isEmpty && d < t.startDate { return false }
        if !t.stopDate.isEmpty && d > t.stopDate { return false }
        return true
    }

    /// 需要时才加载：先读缓存，过期/缺失才发请求。
    public func loadIfNeeded() async {
        if isLoaded, let at = loadedAt, Date().timeIntervalSince(at) < ttl { return }
        if isLoaded { return }        // 内存里已有就不重复拉
        if loadFromCache() { return }

        let alreadyLoading = lock.withLock {
            if loading { return true }
            loading = true
            return false
        }
        if alreadyLoading { return }
        defer { lock.withLock { loading = false } }

        await fetch()
    }

    /// 强制刷新（用户点「更新起售时间」时用）
    public func refresh() async {
        try? FileManager.default.removeItem(at: cacheURL)
        lock.withLock { byCode = [:]; loadedAt = nil }
        await fetch()
    }

    public var count: Int {
        lock.lock(); defer { lock.unlock() }
        return byCode.count
    }

    // MARK: 内部

    @discardableResult
    private func loadFromCache() -> Bool {
        guard let data = try? Data(contentsOf: cacheURL),
              let list = try? JSONDecoder().decode([SaleTime].self, from: data),
              !list.isEmpty else { return false }
        var m: [String: SaleTime] = [:]
        m.reserveCapacity(list.count)
        for t in list { m[t.telecode.uppercased()] = t }
        lock.lock(); byCode = m; loadedAt = Date(); lock.unlock()
        logger?(.info, "起售时间缓存命中：\(list.count) 站", nil)
        return true
    }

    private func fetch() async {
        do {
            // 这个接口数据量大，给足超时；失败也不阻塞主流程
            let res = try await http.get(EP.saleTime,
                                         referer: EP.base + "/otn/leftTicket/init")
            guard let arr = res.dict?["data"] as? [[String: Any]] else {
                logger?(.warn, "起售时间接口无 data",
                        String(res.text.prefix(200)))
                return
            }
            var list: [SaleTime] = []
            list.reserveCapacity(arr.count)
            for d in arr {
                let name = (d["station_name"] as? String) ?? ""
                let code = (d["station_telecode"] as? String) ?? ""
                let t = (d["sale_time"] as? String) ?? ""
                guard !code.isEmpty, t.count == 4 else { continue }
                list.append(SaleTime(
                    stationName: name,
                    telecode: code.uppercased(),
                    rawTime: t,
                    startDate: (d["start_date"] as? String) ?? "",
                    stopDate: (d["stop_date"] as? String) ?? ""))
            }
            guard !list.isEmpty else {
                logger?(.warn, "起售时间解析为空", nil)
                return
            }
            var m: [String: SaleTime] = [:]
            m.reserveCapacity(list.count)
            for t in list { m[t.telecode] = t }
            lock.withLock { byCode = m; loadedAt = Date() }

            if let data = try? JSONEncoder().encode(list) {
                try? data.write(to: cacheURL, options: .atomic)
            }
            logger?(.info, "起售时间已加载：\(list.count) 站", nil)
        } catch {
            logger?(.warn, "起售时间加载失败: \(error.localizedDescription)", nil)
        }
    }
}
