import Foundation

// MARK: - 车站

public struct Station: Identifiable, Hashable, Codable {
    public let name: String        // 中文名
    public let telecode: String    // 电报码，如 BJP
    public let pinyin: String
    public let short: String
    /// 所属城市（station_name.js 的第 8 列）。
    /// 北京南→北京、上海虹桥→上海、陆丰→汕尾、增城→广州。
    /// 关键用途：判断「同城站」。用户选「北京」时 12306 会返回
    /// 北京南/北京丰台的车次，靠这个字段才不会被误过滤掉。
    public let city: String

    public var id: String { telecode }

    /// 该站是不是「城市级节点」（站名即城市名，如 北京 / 上海 / 广州）。
    /// 是的话用户输入的其实是整个城市，应包含同城其它站。
    public var isCityAnchor: Bool { city.isEmpty || city == name }

    /// 全量小写检索串（仅用于 contains 兜底）
    public var searchKey: String { "\(name)\(pinyin)\(short)\(telecode)".lowercased() }

    /// 按匹配优先级分档。数字越小越相关。
    /// 之前把 name+pinyin+short+tele 拼成一个串做 hasPrefix，
    /// 因为串以中文开头，拼音前缀永远匹配不到，导致拼音搜索
    /// 全部退化到 contains → 按文件顺序返回（搜 shen 时
    /// 「林盛堡 linshengpu」排在「沈阳」前面）。
    public func matchTier(_ kw: String) -> Int? {
        let k = kw.lowercased()
        guard !k.isEmpty else { return nil }
        if name == kw { return 0 }                    // 站名完全相同
        if telecode.lowercased() == k { return 1 }    // 电报码
        if short.lowercased() == k { return 1 }       // 拼音缩写完全相同
        if name.hasPrefix(kw) { return 2 }            // 站名前缀
        if pinyin.hasPrefix(k) { return 3 }           // 全拼前缀
        if short.hasPrefix(k) { return 3 }            // 缩写前缀
        if name.contains(kw) { return 4 }             // 站名包含
        if pinyin.contains(k) { return 5 }            // 全拼包含
        if searchKey.contains(k) { return 5 }
        return nil
    }


    public init(name: String, telecode: String, pinyin: String, short: String,
                city: String = "") {
        self.name = name
        self.telecode = telecode
        self.pinyin = pinyin
        self.short = short
        self.city = city
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = c.tolerant(.name, "")
        telecode = c.tolerant(.telecode, "")
        pinyin = c.tolerant(.pinyin, "")
        short = c.tolerant(.short, "")
        city = c.tolerant(.city, "")
    }}

// MARK: - 车次查询结果

/// 席别枚举：与 12306 余票字段一一对应
