import Foundation

// MARK: - 抢票任务

public enum TaskStatus: String, Codable {
    case idle, running, success, stopped, failed
    public var display: String {
        switch self {
        case .idle: return "待启动"
        case .running: return "运行中"
        case .success: return "已抢到"
        case .stopped: return "已停止"
        case .failed: return "失败"
        }
    }
}

public struct GrabTask: Identifiable, Codable {
    public var id = UUID()
    public var name: String
    public var condition: QueryCondition
    public var trains: [String]                       // 允许的车次（空 = 筛选结果全部）
    public var seats: [SeatType]
    public var passengers: [Passenger]
    /// 轮询间隔（秒）。下限 10ms —— 抢票场景高频轮询是刚需。
    /// 默认 500ms。20ms/100ms 会很快触发 12306 限流（实测连续快查后
    /// 三个查询端点同时 cancelled），交给用户在需要时手动调快。
    public var interval: TimeInterval = 0.5
    /// 轮询间隔下限。
    ///
    /// 设成 0.1 而不是 10ms：这是**用户可设的意愿值**，
    /// 真正的下限由 HttpSession.minInterval（全局节流）决定：
    ///   · 普通模式 250ms —— 与原版 Bypass 抓包一致
    ///   · 高速模式 100ms —— 约 8 次/秒
    /// 实际周期 = max(节流, 网络+解析) + interval，界面显示实测频率。
    public static let minInterval: TimeInterval = 0.02
    public static let maxInterval: TimeInterval = 60
    /// 最近若干轮的实际周期（秒），用于在界面上显示真实频率
    public var recentPeriods: [Double] = []

    /// 最近实测频率（次/秒）；样本不足时为 nil。
    ///
    /// 用**中位数**而不是平均：偶发的慢请求（DNS 重解析、TLS 重建）
    /// 会把平均值拉低，让用户误以为间隔没生效。
    public var measuredRate: Double? {
        let recent = recentPeriods.suffix(10)
        guard recent.count >= 3 else { return nil }
        let sorted = recent.sorted()
        let median = sorted[sorted.count / 2]
        guard median > 0 else { return nil }
        return 1.0 / median
    }

    /// 实测周期（秒，中位数）
    public var measuredPeriod: Double? {
        let recent = recentPeriods.suffix(10)
        guard recent.count >= 3 else { return nil }
        let sorted = recent.sorted()
        let median = sorted[sorted.count / 2]
        return median > 0 ? median : nil
    }
    public var maxAttempts: Int = 0                  // 0 = 不限
    public var autoSubmit: Bool = true               // 命中即下单
    /// 新建任务默认启用：否则用户建完任务点「开抢」会毫无反应，
    /// 只看到「没有启用的任务」，体验上等于按钮失灵。
    public var isEnabled: Bool = true
    public var status: TaskStatus = .idle
    public var attempts: Int = 0
    public var lastMessage: String = ""
    public var createdAt: Date = Date()

    /// 无票时走候补，而不是继续死等
    public var waitlistWhenSoldOut: Bool = false

    /// 建任务时锁定的**实际**出发/到达站名。
    ///
    /// 用户选「北京」时，12306 返回的是「北京南」发车的车次。
    /// 若拿 condition.fromStation.name（北京）去比，永远对不上，
    /// 引擎会一直判定「没有候选车次」，表现为「任务在跑但从不命中」。
    /// 建任务那一刻就把该行的真实站点记下来，之后按它精确匹配。
    /// 单订单乘客上限。
    ///
    /// 12306 限制一个订单最多 5 名乘客（超过会被服务端拒绝，
    /// 且报错信息含糊，用户很难判断是哪儿错了）。
    /// 在客户端先拦住，给出明确提示。
    public static let maxPassengersPerOrder = 5

    public var pinnedFrom: String?
    public var pinnedTo: String?

    /// 定时开抢：启动后等到该时刻才开始轮询（对应原版"定时抢票"）
    public var scheduledStart: Date?
    /// 起售时刻之前多少秒就进入轮询（秒）。
    ///
    /// 为什么是提前而不是掐点单发：
    ///   12306 放票有几十到几百毫秒抖动，掐秒发一次很容易错过。
    ///   提前 30s 会跑出 60~600 次尝试，用轮询窗口覆盖放票瞬间，
    ///   命中率远高于单次请求。
    /// 从「起售时间」一键填入时默认 30s。
    public var leadSeconds: Double = 0
    /// 开抢前多少秒预热连接（对应原版 ExactlyOnTimeAhead）
    public var warmupSeconds: Double = 2

    public var displaySeats: String { seats.map(\.displayName).joined(separator: "/") }


    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // name 是任务的身份字段：类型不对就当作坏数据抛错，
        // 由上层的「跳过坏条目」逻辑丢弃。否则会生成一条空名任务，
        // 在界面上变成删不掉的幽灵行。
        if c.contains(.name), (try? c.decode(String.self, forKey: .name)) == nil {
            throw DecodingError.typeMismatch(
                String.self,
                DecodingError.Context(codingPath: c.codingPath + [CodingKeys.name],
                                      debugDescription: "任务名必须是字符串"))
        }
        id = c.tolerant(.id, UUID())
        name = c.tolerant(.name, "")
        condition = c.tolerant(.condition, QueryCondition())
        trains = c.tolerant(.trains, [])
        seats = c.tolerant(.seats, [])
        passengers = c.tolerant(.passengers, [])
        interval = c.tolerant(.interval, 0.5)
        recentPeriods = c.tolerant(.recentPeriods, [])
        maxAttempts = c.tolerant(.maxAttempts, 0)
        autoSubmit = c.tolerant(.autoSubmit, true)
        isEnabled = c.tolerant(.isEnabled, true)
        status = c.tolerant(.status, .idle)
        attempts = c.tolerant(.attempts, 0)
        lastMessage = c.tolerant(.lastMessage, "")
        createdAt = c.tolerant(.createdAt, Date())
        waitlistWhenSoldOut = c.tolerant(.waitlistWhenSoldOut, false)
        pinnedFrom = c.tolerantOptional(.pinnedFrom)
        pinnedTo = c.tolerantOptional(.pinnedTo)
        scheduledStart = c.tolerantOptional(.scheduledStart)
        leadSeconds = c.tolerant(.leadSeconds, 0)
        warmupSeconds = c.tolerant(.warmupSeconds, 2)
    }

    public init(name: String, condition: QueryCondition, trains: [String], seats: [SeatType], passengers: [Passenger], interval: TimeInterval = 0.5, recentPeriods: [Double] = [], maxAttempts: Int = 0, autoSubmit: Bool = true, isEnabled: Bool = true, status: TaskStatus = .idle, attempts: Int = 0, lastMessage: String = "", createdAt: Date = Date(), waitlistWhenSoldOut: Bool = false, pinnedFrom: String? = nil, pinnedTo: String? = nil, scheduledStart: Date? = nil, leadSeconds: Double = 0, warmupSeconds: Double = 2) {
        self.name = name
        self.condition = condition
        self.trains = trains
        self.seats = seats
        self.passengers = passengers
        self.interval = interval
        self.recentPeriods = recentPeriods
        self.maxAttempts = maxAttempts
        self.autoSubmit = autoSubmit
        self.isEnabled = isEnabled
        self.status = status
        self.attempts = attempts
        self.lastMessage = lastMessage
        self.createdAt = createdAt
        self.waitlistWhenSoldOut = waitlistWhenSoldOut
        self.pinnedFrom = pinnedFrom
        self.pinnedTo = pinnedTo
        self.scheduledStart = scheduledStart
        self.leadSeconds = leadSeconds
        self.warmupSeconds = warmupSeconds
    }}

// MARK: - 日志
