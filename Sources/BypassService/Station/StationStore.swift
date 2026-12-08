import Foundation
import BypassNet
import BypassDomain

/// 车站数据：首次启动从 12306 拉取 station_name.js 并缓存到本地。
public final class StationStore {
    public static let shared = StationStore()

    public init() {}

    public private(set) var stations: [Station] = []
    private var byTelecode: [String: Station] = [:]
    private var byName: [String: Station] = [:]

    private let cacheTTL: TimeInterval = 7 * 86400

    /// 车站缓存。跟随 BYPASS_DATA_DIR，与其它数据放在一起，
    /// 避免写不进 Application Support 时每次启动都重新下载。
    private var cacheURL: URL {
        Store.shared.supportDir.appendingPathComponent("stations.json")
    }

    public var isLoaded: Bool { !stations.isEmpty }

    public func loadIfNeeded(using http: HttpSession) async {
        if !stations.isEmpty { return }

        // 缓存有效性：既要没过期，也要**字段完整**。
        //
        // 踩过的坑：给 Station 新增 city 字段后，旧缓存依然能解码
        // （容错解码把 city 补成空串），于是同城判定全部失效——
        // 查「上海→北京南」25 趟里只剩 1 趟，用户以为「搜索坏了」。
        // 所以这里必须校验关键字段，不完整就重新拉。
        if let data = try? Data(contentsOf: cacheURL),
           let attrs = try? FileManager.default.attributesOfItem(atPath: cacheURL.path),
           let modified = attrs[.modificationDate] as? Date,
           Date().timeIntervalSince(modified) < cacheTTL,
           let list = try? JSONDecoder().decode([Station].self, from: data),
           !list.isEmpty,
           Self.isCacheComplete(list) {
            apply(list)
            return
        }

        do {
            let res = try await http.get(EP.stationJS)
            let list = Self.parse(res.text)
            if !list.isEmpty {
                apply(list)
                if let data = try? JSONEncoder().encode(list) { try? data.write(to: cacheURL) }
            }
        } catch {
            // 网络失败时退回旧缓存（即使过期）
            if let data = try? Data(contentsOf: cacheURL),
               let list = try? JSONDecoder().decode([Station].self, from: data) {
                apply(list)
            }
        }
    }

    /// 注入车站列表。internal 以便离线测试直接构造数据。
    public func apply(_ list: [Station]) {
        stations = list
        byTelecode = Dictionary(uniqueKeysWithValues: list.map { ($0.telecode, $0) })
        byName = Dictionary(list.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
    }

    /// station_name.js 形如 var station_names='@bjb|北京北|VAP|beijingbei|bjb|0@...'
    public static func parse(_ text: String) -> [Station] {
        guard let start = text.firstIndex(of: "'"), let end = text.lastIndex(of: "'"), start < end else { return [] }
        let body = text[text.index(after: start)..<end]
        var out: [Station] = []
        out.reserveCapacity(3000)
        for chunk in body.split(separator: "@") where !chunk.isEmpty {
            let f = chunk.split(separator: "|", omittingEmptySubsequences: false)
            guard f.count >= 5 else { continue }
            let name = String(f[1]).trimmingCharacters(in: .whitespaces)
            let tele = String(f[2]).trimmingCharacters(in: .whitespaces).uppercased()
            guard !name.isEmpty, tele.count == 3 else { continue }
            // 第 8 列（index 7）是所属城市：@bjn|北京南|VNP|beijingnan|bjn|3|0357|北京|||
            let city = f.count > 7
                ? String(f[7]).trimmingCharacters(in: .whitespaces)
                : ""
            out.append(Station(name: name, telecode: tele,
                               pinyin: String(f[3]), short: String(f[4]),
                               city: city))
        }
        return out
    }

    /// 缓存里必须带上判定同城所需的关键字段。
    /// 抽查前若干个，避免逐条遍历 3000+ 记录。
    public static func isCacheComplete(_ list: [Station]) -> Bool {
        let sample = list.prefix(200)
        let withCity = sample.filter { !$0.city.isEmpty }.count
        // 允许少量缺失（个别站在源数据里就没有城市），
        // 但绝大多数必须有，否则说明是旧版缓存。
        return withCity >= sample.count / 2
    }

    public func station(telecode: String) -> Station? { byTelecode[telecode.uppercased()] }
    public func station(name: String) -> Station? { byName[name] }

    /// 车站搜索。分档排序，不再按文件顺序：
    ///   0 站名完全相同 ＞ 1 电报码/拼音缩写完全相同 ＞ 2 站名前缀
    ///   ＞ 3 全拼前缀 ＞ 4 站名包含 ＞ 5 全拼包含
    /// 同档内按「站名短者优先」，大站通常名字短。
    public func search(_ kw: String, limit: Int = 40) -> [Station] {
        let raw = kw.trimmingCharacters(in: .whitespaces)
        guard !raw.isEmpty else { return [] }

        var buckets: [[Station]] = Array(repeating: [], count: 6)
        for s in stations {
            guard let tier = s.matchTier(raw) else { continue }
            buckets[tier].append(s)
        }

        var out: [Station] = []
        out.reserveCapacity(limit)
        for b in buckets {
            // 同档内：主要枢纽优先 → 名字短者优先 → 字典序
            for s in b.sorted(by: { a, c in
                let ra = StationPriority.rank(a.name)
                let rc = StationPriority.rank(c.name)
                if ra != rc { return ra < rc }
                if a.name.count != c.name.count { return a.name.count < c.name.count }
                return a.name < c.name
            }) {
                out.append(s)
                if out.count >= limit { return out }
            }
        }
        return out
    }

    /// 命中总数（用于 UI 显示「还有 N 个」）
    public func matchCount(_ kw: String) -> Int {
        let raw = kw.trimmingCharacters(in: .whitespaces)
        guard !raw.isEmpty else { return 0 }
        return stations.reduce(0) { $0 + ($1.matchTier(raw) != nil ? 1 : 0) }
    }

    /// 加载失败时的兜底：至少让常见大站可用
    public static let fallback: [Station] = [
        Station(name: "北京", telecode: "BJP", pinyin: "beijing", short: "bj"),
        Station(name: "北京南", telecode: "VNP", pinyin: "beijingnan", short: "bjn"),
        Station(name: "北京西", telecode: "BXP", pinyin: "beijingxi", short: "bjx"),
        Station(name: "上海", telecode: "SHH", pinyin: "shanghai", short: "sh"),
        Station(name: "上海虹桥", telecode: "AOH", pinyin: "shanghaihongqiao", short: "shhq"),
        Station(name: "广州南", telecode: "IZQ", pinyin: "guangzhounan", short: "gzn"),
        Station(name: "深圳北", telecode: "IOQ", pinyin: "shenzhenbei", short: "szb"),
        Station(name: "杭州东", telecode: "HGH", pinyin: "hangzhoudong", short: "hzd"),
        Station(name: "南京南", telecode: "NKH", pinyin: "nanjingnan", short: "njn"),
        Station(name: "成都东", telecode: "ICW", pinyin: "chengdudong", short: "cdd"),
        Station(name: "武汉", telecode: "WHN", pinyin: "wuhan", short: "wh"),
        Station(name: "西安北", telecode: "EAY", pinyin: "xianbei", short: "xab"),
    ]
}
