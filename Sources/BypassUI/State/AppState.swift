import Foundation
import BypassService
import BypassNet
import BypassDomain
import SwiftUI
import AppKit

/// 启动时待切换的页面（由 --page 参数设置）
enum PendingPage {
    nonisolated(unsafe) static var name: String?
}

/// 全局应用状态
@MainActor
final class AppState: ObservableObject {
    /// 全局单例：App、AppDelegate 与无界面模式共享同一份状态
    static let shared = AppState()

    private var bootstrapped = false

    /// 幂等启动：多处调用只执行一次
    /// 仅供调试参数使用：造一条示例任务
    /// 登录后执行一次预置查询（供 --showresults 调试用）
    func runPendingAutoQuery() async {
        guard let spec = pendingAutoQuery else { return }
        pendingAutoQuery = nil
        let parts = spec.split(separator: "|").map(String.init)
        guard parts.count == 2,
              let f = stations.station(name: parts[0]),
              let t = stations.station(name: parts[1]) else {
            engine.log(.warn, "预置查询车站找不到: \(spec)")
            return
        }
        fromText = f.name; toText = t.name
        condition.fromStation = f; condition.toStation = t
        condition.date = Calendar.current.date(byAdding: .day, value: 2, to: Date()) ?? Date()
        selection = .query
        await query()
    }

    func seedDemoTask() async {
        await stations.loadIfNeeded(using: http)
        var cond = QueryCondition()
        cond.fromStation = stations.station(name: "北京")
        cond.toStation = stations.station(name: "上海")
        cond.seatFilter = [.ze, .zy]
        let pax = Passenger(code: "1", name: "张三", idTypeCode: "1",
                            idNo: "4415***********115",
                            passengerTypeName: "成人", phone: "186****0209",
                            isSelected: true, allEncStr: "X")
        var t = GrabTask(name: "G1 北京→上海", condition: cond,
                         trains: ["G1"], seats: [.ze], passengers: [pax])
        t.attempts = 12
        t.lastMessage = "出票成功，订单号 EF90721078"
        engine.addTask(t)
        selection = .tasks
    }

    func bootstrapIfNeeded() async {
        guard !bootstrapped else { return }
        bootstrapped = true
        await bootstrap()
        // 标记启动完成：登录门据此判断「现在才是真的未登录」，
        // 而不是把「还没检查完」当成未登录去自动出码。
        bootReady = true
    }

    /// 启动流程（含免扫码恢复）是否已完成
    @Published private(set) var bootReady = false

    // 服务
    let http = HttpSession()
    lazy var tickets = TicketService(http: http)
    lazy var login = LoginService(http: http)
    lazy var engine = GrabEngine(http: http)
    lazy var saleTimes = SaleTimeService(http: http)
    lazy var serverConfig = ServerConfigService(http: http)
    lazy var waitlist = WaitlistService(http: http)
    lazy var extra = ExtraInfoService(http: http)

    let stations = StationStore.shared
    lazy var orderQuery = OrderQueryService(http: http)

    /// 订单列表
    @Published var orders: [OrderRecord] = []
    /// 未完成（待支付）订单
    @Published var pendingOrders: [OrderRecord] = []
    /// 候补订单（12306 afterNateOrder/queryQueue）
    @Published var waitlistOrders: [WaitlistOrder] = []

    /// 本地下单成功后立即记下的订单，用于在服务端尚未返回时也能在
    /// 「我的订单 → 待支付」里看到。刷新时与服务端结果合并，
    /// 而不是被整体覆盖——否则刚抢到就刷新一次就消失了。
    private var localPendingOrders: [OrderRecord] = []
    /// 本地记录的保留时长：超过这个时间服务端仍查不到，认为是无效单
    private let localPendingTTL: TimeInterval = 15 * 60
    private var localPendingAt: [String: Date] = [:]
    @Published var ordersLoading = false
    @Published var ordersError: String?

    /// 刚抢到的票（用于界面强提示）
    struct SuccessInfo: Equatable {
        var trainCode = ""
        var seat = ""
        var orderId = ""
        var from = ""
        var to = ""
        var date = ""
        var at = Date()
    }
    @Published var lastSuccess: SuccessInfo?
    @Published var showSuccessBanner = false

    // 查询
    @Published var condition = QueryCondition()
    @Published var results: [TrainResult] = []
    @Published var querying = false
    @Published var lastQueryError: String?

    // 登录
    @Published var loginState: LoginState = .loggedOut
    @Published var qrImage: NSImage?
    @Published var passengers: [Passenger] = []
    /// 账号信息（用户名/问候语/会员等级），登录后拉一次
    @Published var account: AccountInfo?

    /// 检查更新的回调，由入口层注入（BypassUI 不依赖 Sparkle）。
    /// 为 nil 表示当前构建没有更新能力（例如未链接 Sparkle 的 debug 构建）。
    nonisolated(unsafe) static var onCheckUpdates: (() -> Void)?
    /// 当前版本号（由入口层注入，避免 UI 读 Bundle 的歧义）
    nonisolated(unsafe) static var versionText: String = ""
    /// 会话校验遇到网络问题时置位（不影响登录态，仅提示）
    @Published var hasSessionWarning = false
    /// 乘客请求是否在途（幂等去重用）
    private var passengersLoading = false
    /// 上次成功拉取乘客的时间（去重窗口）
    private var passengersLoadedAt: Date?
    /// 扫码轮询任务句柄，用于取消上一轮，避免重复轮询
    private var loginPollTask: Task<Void, Never>?

    // 车站选择
    @Published var fromText = ""
    @Published var toText = ""
    @Published var fromCandidates: [Station] = []
    @Published var toCandidates: [Station] = []

    // 设置
    @Published var proxy = ProxySetting() {
        didSet { http.proxy = proxy; if !isLoadingConfig { persist() } }
    }
    @Published var pollInterval: Double = 3 { didSet { if !isLoadingConfig { persist() } } }

    /// 高速轮询：把全局节流从 250ms 降到 100ms。
    /// 默认关闭 —— 250ms 与原版抓包一致，更保守。
    @Published var fastPolling = true {
        didSet {
            http.minInterval = fastPolling ? 0.02 : 0.25
            if !isLoadingConfig { persist() }
        }
    }
    @Published var autoStopOnHit = true { didSet { if !isLoadingConfig { persist() } } }

    /// 加载配置期间抑制自动保存，避免反复写盘
    private var isLoadingConfig = false
    @Published var musicDirHint: String = ""

    // 导航
    @Published var selection: NavItem = .query

    /// 待执行的预置查询「出发|到达」，由入口设置
    nonisolated(unsafe) static var pendingAutoQuerySpec: String?
    private var pendingAutoQuery: String? {
        get { Self.pendingAutoQuerySpec }
        set { Self.pendingAutoQuerySpec = newValue }
    }

    enum NavItem: String, CaseIterable, Identifiable {
        case query = "车票查询"
        case tasks = "抢票任务"
        case orders = "我的订单"
        case logs = "运行日志"
        case settings = "设置"
        var id: String { rawValue }
        var icon: String {
            switch self {
            case .query: return "magnifyingglass"
            case .tasks: return "bolt.horizontal"
            case .orders: return "ticket"
            case .logs: return "list.bullet.rectangle"
            case .settings: return "gearshape"
            }
        }
    }

    init() {
        // 出票成功：必须有明确的界面反馈，否则用户完全不知道抢到了。
        engine.onSuccess = { [weak self] task, train, seat, orderId in
            guard let self else { return }
            self.lastSuccess = SuccessInfo(
                trainCode: train.trainCode,
                seat: seat.displayName,
                orderId: orderId,
                from: train.fromStation,
                to: train.toStation,
                date: train.trainDate,
                at: Date())
            self.showSuccessBanner = true
            // 结果页也挂上订单号。
            // 必须按 TrainResult.id 精确匹配：同一车次号有多个区间
            // （G6177 陆丰→广州南 / 汕尾→广州南），只比车次号会把
            // 没抢到的那些行也标成「已抢到」。
            self.results = self.results.map { r in
                var x = r
                if x.id == train.id { x.orderId = orderId }
                return x
            }

            // 抢到的票要立刻出现在「我的订单 → 待支付」里。
            // 素材全部来自本地已知信息：不额外请求 12306，
            // 也不假装是服务器返回的订单（isPendingPay 标记来源）。
            let rec = OrderRecord(
                orderId: orderId,
                trainDate: train.trainDate,
                trainCode: train.trainCode,
                fromStation: train.fromStation,
                toStation: train.toStation,
                startTime: train.startTime,
                arriveTime: train.arriveTime,
                seatTypeName: seat.displayName,
                passengerNames: task.passengers.map(\.name).joined(separator: "、"),
                ticketPrice: "",
                isPendingPay: true,
                orderDate: DateFormatter.localizedString(
                    from: Date(), dateStyle: .short, timeStyle: .short))
            if !self.localPendingOrders.contains(where: { $0.orderId == rec.orderId }) {
                self.localPendingOrders.insert(rec, at: 0)
                self.localPendingAt[rec.orderId] = Date()
            }
            if !self.pendingOrders.contains(where: { $0.orderId == rec.orderId }) {
                self.pendingOrders.insert(rec, at: 0)
            }
        }
        engine.onAutoStop = { [weak self] in
            guard let self else { return }
            self.engine.log(.info, "所有任务已停止")
        }
        engine.onSessionExpired = { [weak self] in
            guard let self else { return }
            self.loginState = .failed("登录已过期，请重新扫码")
            self.passengers = []
            self.selection = .query
        }
        http.logger = { [weak self] level, text, detail in
            Task { @MainActor in self?.engine.log(level, text, detail) }
        }
        tickets.logger = http.logger
        // 让查询优先使用服务端下发的 queryUrl
        tickets.serverConfig = serverConfig
        login.logger = http.logger
        musicDirHint = SoundPlayer.shared.customFiles.isEmpty
            ? "未找到自定义音频（将使用系统提示音）"
            : "已加载 \(SoundPlayer.shared.customFiles.count) 个音频文件"
    }

    // MARK: 启动

    func bootstrap() async {
        loadPersisted()
        Store.shared.pruneLogs()
        engine.log(.info, "BypassMac 启动")
        await stations.loadIfNeeded(using: http)
        if stations.stations.isEmpty {
            engine.log(.warn, "车站数据加载失败，使用内置常用站兜底")
        } else {
            engine.log(.info, "车站数据就绪：\(stations.stations.count) 个")
        }
        // 服务端配置：queryUrl 决定查询端点，必须尽早拿到
        serverConfig.logger = { [weak self] level, text, detail in
            self?.engine.log(level, "[配置] \(text)", detail)
        }

        // 起售时间：后台加载，失败不影响使用
        saleTimes.logger = { [weak self] level, text, detail in
            self?.engine.log(level, "[起售] \(text)", detail)
        }

        // 通知：把它的诊断接到日志，便于确认授权是否真的成功
        Notifier.shared.logger = { [weak self] level, text in
            self?.engine.log(level, "[通知] \(text)")
        }
        Notifier.shared.requestPermission()

        // 恢复上次的会话 cookie。
        //
        // 关键：恢复之后**不能**再访问 /otn/login/init ——
        // 那个页面会让服务端下发新的 JSESSIONID，覆盖掉刚恢复的会话，
        // 表现为「登录态每次启动都失效」。只有在没有可用 cookie 时才初始化。
        let restored = CookieStore.shared.restore()
        if restored > 0 {
            engine.log(.info, "已恢复 \(restored) 个登录 cookie（免扫码）")
        } else {
            try? await login.initSession()
        }

        // 免扫码恢复：cookie 仍有效则直接进入已登录态并拉乘客
        let savedUser = Store.shared.loadConfig().lastLoginUser
        // 验证会话与拉乘客是同一个接口，直接复用返回的乘客，
        // 不再单独发起一次 getPassengerDTOs。
        switch await login.checkSession(knownUser: savedUser) {
        case .valid(let list):
            loginState = login.state
            // 校验请求会刷新 JSESSIONID 有效期，立即落盘以延长免扫码寿命
            CookieStore.shared.save()
            engine.log(.info, "登录态仍有效（\(loginUser)），免扫码")
            passengers = list
            passengersLoadedAt = Date()
            engine.log(.info, "乘客 \(list.count) 人")
            account = await login.fetchAccountInfo()

        case .expired:
            loginState = login.state
            engine.log(.info, "登录态已过期，需要重新扫码")

        case .unreachable(let why):
            // 网络问题不能把人登出：保留 cookie 与登录态，
            // 让用户能继续看已有数据，稍后重试即可。
            loginState = login.state
            if isLoggedIn {
                engine.log(.warn, "会话校验暂时失败（\(why)），保留登录态")
                hasSessionWarning = true
            } else {
                engine.log(.warn, "会话校验失败（\(why)）")
            }
        }

        // ⚠️ 启动顺序约定（踩过两次坑，别再调换）：
        //
        //   1) CookieStore.restore()          —— 先把登录 cookie 装回来
        //   2) login.checkSession()           —— 启动后**第一个**业务请求
        //   3) 其它一切（配置 / 起售时间 / 订单…）
        //
        // 原因：12306 对未认证请求会下发新的 JSESSIONID，
        // 如果在 2) 之前发起任何请求，刚恢复的会话就会被匿名会话覆盖，
        // 表现为「明明 cookie 没过期，却每次启动都掉登录」。
        // login/conf 与起售时间都曾因为跑在 2) 之前而踩中这个问题。
        await serverConfig.refreshIfStale()
        await saleTimes.loadIfNeeded()
        notifySaleTimesLoaded()

        await TimeSync.shared.sync(using: http)
        engine.log(.info, "服务器时间校准：\(TimeSync.shared.description)")
    }

    // MARK: 持久化

    func loadPersisted() {
        isLoadingConfig = true
        defer { isLoadingConfig = false }
        let cfg = Store.shared.loadConfig()
        proxy = cfg.proxy
        pollInterval = cfg.pollInterval
        autoStopOnHit = cfg.autoStopOnHit
        fastPolling = cfg.fastPolling
        http.minInterval = fastPolling ? 0.02 : 0.25
        engine.tasks = cfg.tasks.map { t in
            var n = t
            // 重启后任务应为待启动状态，不应自动开抢
            if n.status == .running { n.status = .idle }
            return n
        }
        if let f = cfg.lastFromTelecode.flatMap({ stations.station(telecode: $0) }) {
            condition.fromStation = f; fromText = f.name
        }
        if let t = cfg.lastToTelecode.flatMap({ stations.station(telecode: $0) }) {
            condition.toStation = t; toText = t.name
        }
        engine.log(.info, "已载入 \(engine.tasks.count) 个历史任务")
    }

    func persist() {
        var cfg = Store.shared.loadConfig()
        cfg.proxy = proxy
        cfg.pollInterval = pollInterval
        cfg.autoStopOnHit = autoStopOnHit
        cfg.fastPolling = fastPolling
        cfg.tasks = engine.tasks
        cfg.lastFromTelecode = condition.fromStation?.telecode
        cfg.lastToTelecode = condition.toStation?.telecode
        if !Store.shared.saveConfig(cfg) {
            engine.log(.warn, "配置保存失败")
        }
    }

    // MARK: 车站

    func searchFrom(_ kw: String) {
        fromText = kw
        fromCandidates = stations.search(kw, limit: 60)
        // 直接输入完整站名时也要能查询，不必非得点下拉。
        // 只有精确同名才算，避免「北京」误匹配「北京北」。
        if let exact = fromCandidates.first(where: { $0.name == kw }),
           condition.fromStation?.telecode != exact.telecode {
            condition.fromStation = exact
        } else if kw.isEmpty {
            condition.fromStation = nil
        }
    }
    func searchTo(_ kw: String) {
        toText = kw
        toCandidates = stations.search(kw, limit: 60)
        if let exact = toCandidates.first(where: { $0.name == kw }),
           condition.toStation?.telecode != exact.telecode {
            condition.toStation = exact
        } else if kw.isEmpty {
            condition.toStation = nil
        }
    }
    func pickFrom(_ s: Station) {
        condition.fromStation = s
        fromText = s.name
        fromCandidates = []
    }
    func pickTo(_ s: Station) {
        condition.toStation = s
        toText = s.name
        toCandidates = []
    }
    /// 交换出发与到达。
    /// 任一方为空时不交换——否则用户只填了出发站、误点交换，
    /// 已输入的站会被空值覆盖（实测踩过）。
    func swapStations() {
        let hasFrom = condition.fromStation != nil || !fromText.isEmpty
        let hasTo = condition.toStation != nil || !toText.isEmpty
        guard hasFrom && hasTo else {
            showToast("先填好出发与到达再交换")
            return
        }
        let f = condition.fromStation
        condition.fromStation = condition.toStation
        condition.toStation = f
        let ft = fromText
        fromText = toText
        toText = ft
    }

    // MARK: 查询

    func query() async {
        guard condition.isValid else {
            lastQueryError = "请选择出发站与到达站"
            return
        }
        querying = true
        lastQueryError = nil
        defer { querying = false }
        do {
            let all = try await tickets.query(condition)
            results = TicketService.filter(all, by: condition)
            engine.log(.info, "筛选后 \(results.count) 趟")
            persist()
        } catch {
            lastQueryError = error.localizedDescription
            engine.log(.error, "查询失败: \(error.localizedDescription)")
        }
    }

    // MARK: 登录

    func startLogin() async {
        engine.log(.info, "▶ 点击了扫码登录，开始出码")
        // 每次出码都先停掉上一轮轮询，否则连点几次「刷新二维码」
        // 会同时跑多个轮询任务：请求翻倍、乘客被重复拉取，
        // 而且旧任务可能一直停在 loggedIn 状态空转。
        stopLoginPolling()
        do {
            let b64 = try await login.createQR()
            qrImage = Self.decodePNG(b64)
            loginState = login.state
            pollLogin()
            engine.log(.info, "二维码已就绪，等待扫码")
        } catch {
            loginState = .failed(error.localizedDescription)
            engine.log(.error, "生成二维码失败: \(error.localizedDescription)")
        }
    }

    private func stopLoginPolling() {
        loginPollTask?.cancel()
        loginPollTask = nil
    }

    private func pollLogin() {
        stopLoginPolling()
        loginPollTask = Task { [weak self] in
            guard let self else { return }
            defer { Task { @MainActor in self.loginPollTask = nil } }
            var running = true
            while running && !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                do {
                    let cont = try await self.login.pollQR()
                    let st = self.login.state
                    await MainActor.run {
                        self.loginState = st
                        self.engine.log(.info, "扫码轮询: \(st)")
                    }
                    running = cont
                } catch {
                    await MainActor.run {
                        self.loginState = .failed(error.localizedDescription)
                    }
                    running = false
                }
            }
            // 只在**本次轮询**确实换到登录态时才收尾。
            // 之前无条件判断 login.state，导致「启动时已是登录态」
            // 的情况下也要再拉一次乘客（日志里出现 3 次重复请求）。
            let justLoggedIn: Bool = {
                if case .loggedIn = self.login.state { return true }
                return false
            }()
            if justLoggedIn {
                CookieStore.shared.save()
                self.persistLoginUser()
                await self.loadPassengers()
                self.account = await self.login.fetchAccountInfo()
            }
        }
    }

    /// 记住当前账号名，供下次 cookie 恢复时显示真实用户名
    private func persistLoginUser() {
        let name = loginUser
        guard !name.isEmpty, name != "已登录" else { return }
        var cfg = Store.shared.loadConfig()
        guard cfg.lastLoginUser != name else { return }
        cfg.lastLoginUser = name
        _ = Store.shared.saveConfig(cfg)
    }

    /// 拉取乘客名单。
    ///
    /// 幂等：启动时有三条路径可能调它（bootstrap 恢复登录、
    /// pollLogin 收尾、RootGate 的 onChange），实测会连发 3~4 次
    /// 同一请求。这里用 in-flight 标记 + 2s 去重窗口收敛成一次。
    func loadPassengers() async {
        if passengersLoading { return }
        if !passengers.isEmpty,
           let at = passengersLoadedAt,
           Date().timeIntervalSince(at) < 2 {
            return
        }
        passengersLoading = true
        defer { passengersLoading = false }
        do {
            passengers = try await login.fetchPassengers()
            passengersLoadedAt = Date()
            engine.log(.info, "乘客 \(passengers.count) 人")
        } catch {
            engine.log(.error, "拉取乘客失败: \(error.localizedDescription)")
        }
    }

    /// 是否已登录（供 UI 统一判断，避免多处重复 switch）
    var isLoggedIn: Bool {
        if case .loggedIn = loginState { return true }
        return false
    }

    /// 当前登录用户名
    var loginUser: String {
        if case .loggedIn(let u) = loginState { return u }
        return ""
    }

    func logout() async {
        await login.logout()
        loginState = .loggedOut
        passengers = []
        qrImage = nil
    }

    private static func decodePNG(_ b64: String) -> NSImage? {
        // 12306 返回的是 "data:image/png;base64,..." 或纯 base64
        var s = b64
        if let r = s.range(of: "base64,") { s = String(s[r.upperBound...]) }
        guard let data = Data(base64Encoded: s, options: .ignoreUnknownCharacters) else { return nil }
        return NSImage(data: data)
    }

    // MARK: 详情（票价/经停）

    @Published var priceCache: [String: [String: String]] = [:]
    @Published var stopsCache: [String: [ExtraInfoService.Stop]] = [:]

    func loadPrices(for t: TrainResult) async {
        guard priceCache[t.id] == nil else { return }
        do {
            let p = try await extra.prices(train: t, date: condition.dateString)
            priceCache[t.id] = p
        } catch {
            engine.log(.warn, "票价查询失败 \(t.trainCode): \(error.localizedDescription)")
        }
    }

    func loadStops(for t: TrainResult) async {
        guard stopsCache[t.id] == nil else { return }
        do {
            stopsCache[t.id] = try await extra.stops(train: t, date: condition.dateString)
        } catch {
            engine.log(.warn, "经停查询失败 \(t.trainCode): \(error.localizedDescription)")
        }
    }

    /// 刷新订单（历史 + 未完成）
    func loadOrders() async {
        guard !ordersLoading else { return }
        ordersLoading = true
        ordersError = nil
        defer { ordersLoading = false }

        let serverPending = await orderQuery.noCompleteOrders()
        let list = await orderQuery.queryOrders(pageSize: 20)
        waitlistOrders = await waitlist.listReserveOrders()

        // 服务端已经报出来的单号（含历史），从本地待确认里摘掉
        let known = Set(serverPending.map(\.orderId)).union(list.map(\.orderId))
        let now = Date()
        localPendingOrders.removeAll { rec in
            if known.contains(rec.orderId) {
                localPendingAt[rec.orderId] = nil
                return true
            }
            let added = localPendingAt[rec.orderId] ?? now
            if now.timeIntervalSince(added) > localPendingTTL {
                localPendingAt[rec.orderId] = nil
                engine.log(.warn, "本地订单 \(rec.orderId) 服务端 15 分钟内未出现，已移除")
                return true
            }
            return false
        }

        // 服务端结果 + 尚未确认的本地记录（本地在前，用户刚抢到的优先看到）
        var merged = localPendingOrders
        for p in serverPending where !merged.contains(where: { $0.orderId == p.orderId }) {
            merged.append(p)
        }
        pendingOrders = merged
        orders = list
        if pendingOrders.isEmpty && list.isEmpty && waitlistOrders.isEmpty {
            ordersError = "没有查到订单（可能尚未登录，或该账号近期无订单）"
        }
        engine.log(.info, "订单刷新：未完成 \(pendingOrders.count) 条（本地 \(localPendingOrders.count)）"
                   + " / 候补 \(waitlistOrders.count) 条 / 历史 \(list.count) 条")
    }


    // MARK: 任务

    func createTaskFromQuery() {
        guard condition.isValid else { return }
        let selected = passengers.filter(\.isSelected)
        let seats = condition.seatFilter.isEmpty
            ? [.ze, .zy, .yz, .rw, .yw]
            : Array(condition.seatFilter)
        var t = GrabTask(
            name: "\(condition.fromStation?.name ?? "")→\(condition.toStation?.name ?? "") \(condition.dateString)",
            condition: condition,
            trains: [],
            seats: seats,
            passengers: selected
        )
        t.interval = pollInterval
        t.isEnabled = true
        engine.addTask(t)
        engine.log(.info, "任务已创建，乘客 \(selected.count) 人")
        persist()
        selection = .tasks
    }

    /// 起售时间就绪后刷新界面（取消/定时控件要显示放票时刻）
    @Published var saleTimesVersion = 0

    private func notifySaleTimesLoaded() {
        saleTimesVersion &+= 1
    }

    /// 所选出发站的起售时间
    var fromSaleTime: SaleTime? {
        guard let s = condition.fromStation else { return nil }
        return saleTimes.saleTime(telecode: s.telecode)
    }

    /// 所选到达站的起售时间
    var toSaleTime: SaleTime? {
        guard let s = condition.toStation else { return nil }
        return saleTimes.saleTime(telecode: s.telecode)
    }

    /// 本次乘车日期的放票时刻。
    ///
    /// 12306 是「出发站起售」——北京南 12:45 放票，意味着 12:45 之后
    /// 才能买到从北京南出发的票。所以定时抢票要用**出发站**的时刻。
    func saleTimeForQuery() -> SaleTime? {
        guard let s = condition.fromStation else { return nil }
        return saleTimes.saleTime(telecode: s.telecode)
    }

    /// 任务实际生效的间隔 = 用户设定值 与 全局节流 的较大者。
    /// 界面必须显示这个值，否则「设 20ms 显示 20ms、实际 250ms」会误导用户。
    func effectiveInterval(_ t: GrabTask) -> TimeInterval {
        max(t.interval, http.minInterval)
    }

    /// 设定值是否被全局节流抬高
    func intervalIsClamped(_ t: GrabTask) -> Bool {
        http.minInterval > t.interval + 0.0001
    }

    func startGrab() {
        guard !engine.running else { return }
        if engine.tasks.isEmpty {
            toast = "还没有任务，先在「车票查询」里点车次右侧的 +"
            selection = .query
            return
        }
        engine.log(.info, "正在校准时间并启动…")
        Task {
            await TimeSync.shared.sync(using: http)
            engine.startAll()
            selection = .tasks
            toast = "已开始抢票（\(engine.tasks.filter(\.isEnabled).count) 个任务）"
        }
    }

    /// 短暂提示（自动消失）
    @Published var toast: String?
    func showToast(_ msg: String) {
        // 同时写一条日志：toast 只闪 2.5 秒，用户来不及看，
        // 排查「点了没反应」时也完全没有线索。
        engine.log(.info, msg)
        toast = msg
        Task {
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if toast == msg { toast = nil }
        }
    }
}
