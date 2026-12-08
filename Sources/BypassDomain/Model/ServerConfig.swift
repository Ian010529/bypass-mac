import Foundation

/// 服务端运行配置（`/otn/login/conf`）。
///
/// 抓包实测（#93）字段：
///   queryUrl              leftTicket/queryG   ← 权威查询端点，会随迁移变化
///   is_uam_login          Y                   ← 走 uamtk 换登录态
///   is_sweep_login        Y                   ← 支持扫码
///   is_login_passCode     N                   ← 是否需要图形验证码
///   now / nowStr         服务器当前时间       ← 可用于时间校准
///   yy_ticket_query       reservationTicket/query   ← 预约票端点
///   is_open_updateHBTime  Y                   ← 候补相关开关
///
/// 为什么需要它：
///   12306 会在调图/迁移时改掉 queryUrl。若客户端写死端点，
///   某天会突然「查询不到任何车次」。定期拉 conf 才能及时跟上。
public struct ServerConfig: Codable, Hashable {
    /// 查询端点，相对 /otn/，如 "leftTicket/queryG"
    public var queryUrl: String
    /// 预约票端点
    public var reservationQueryUrl: String
    public var supportsUAMLogin: Bool
    public var supportsSweepLogin: Bool
    public var requiresPassCode: Bool
    public var waitlistTimeSwitch: Bool
    /// 服务端当前毫秒时间戳（0 表示未提供）
    public var serverMillis: Int64
    public var serverTimeText: String
    /// 拉取时刻（本地）
    public var fetchedAt: Date

    public init(queryUrl: String = "", reservationQueryUrl: String = "",
                supportsUAMLogin: Bool = false, supportsSweepLogin: Bool = false,
                requiresPassCode: Bool = false, waitlistTimeSwitch: Bool = false,
                serverMillis: Int64 = 0, serverTimeText: String = "",
                fetchedAt: Date = Date()) {
        self.queryUrl = queryUrl
        self.reservationQueryUrl = reservationQueryUrl
        self.supportsUAMLogin = supportsUAMLogin
        self.supportsSweepLogin = supportsSweepLogin
        self.requiresPassCode = requiresPassCode
        self.waitlistTimeSwitch = waitlistTimeSwitch
        self.serverMillis = serverMillis
        self.serverTimeText = serverTimeText
        self.fetchedAt = fetchedAt
    }

    /// 完整的查询路径（"leftTicket/queryG" → "/otn/leftTicket/queryG"）
    public var queryPath: String {
        guard !queryUrl.isEmpty else { return "" }
        if queryUrl.hasPrefix("/") { return queryUrl }
        return "/otn/" + queryUrl
    }

    /// 服务端时间与本地时间的偏移（秒）。
    /// 正值表示服务端更快。取 0 表示数据不可用。
    public func clockOffset(now: Date = Date()) -> TimeInterval? {
        guard serverMillis > 0 else { return nil }
        let server = Date(timeIntervalSince1970: Double(serverMillis) / 1000)
        return server.timeIntervalSince(now)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        queryUrl = c.tolerant(.queryUrl, "")
        reservationQueryUrl = c.tolerant(.reservationQueryUrl, "")
        supportsUAMLogin = c.tolerant(.supportsUAMLogin, false)
        supportsSweepLogin = c.tolerant(.supportsSweepLogin, false)
        requiresPassCode = c.tolerant(.requiresPassCode, false)
        waitlistTimeSwitch = c.tolerant(.waitlistTimeSwitch, false)
        serverMillis = c.tolerant(.serverMillis, 0)
        serverTimeText = c.tolerant(.serverTimeText, "")
        fetchedAt = c.tolerant(.fetchedAt, Date())
    }
}
