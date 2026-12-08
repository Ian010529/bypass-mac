import Foundation
import BypassNet
import BypassDomain

/// 抢票引擎：多任务并发轮询，命中即下单。
///
/// 设计要点（对应原版行为）：
///  - 每个任务独立轮询间隔，互不阻塞
///  - 同一时间只有一个任务在"下单"，避免并发冲突导致全失败
///  - 命中后按席别优先级尝试，失败自动退回继续轮询
///  - 支持最大尝试次数与手动停止
@MainActor
public final class GrabEngine: ObservableObject {
    @Published public private(set) var running = false
    @Published public var tasks: [GrabTask] = []
    @Published public var logs: [LogEntry] = []
    @Published public var lastHit: String?

    private let http: HttpSession
    private let tickets: TicketService
    private let order: OrderService
    private var loops: [UUID: Task<Void, Never>] = [:]
    private var notifier: Notifier? = Notifier.shared
    private let orderQuery: OrderQueryService
    private let waitlist: WaitlistService

    /// 保证同一时刻只有一个下单动作。
    /// 本类已是 @MainActor，任务体天然串行，用标志位即可；
    /// 不能用 NSLock 跨 await 持锁（Swift 6 视为错误，且有死锁风险）。
    private var isOrdering = false

    public var onSuccess: ((GrabTask, TrainResult, SeatType, String) -> Void)?
    /// 下单进度（占座/排队等），用于界面实时反馈
    public var onOrderProgress: ((OrderProgress) -> Void)?
    public var onAutoStop: (() -> Void)?      // 命中后自动停所有任务
    public var onSessionExpired: (() -> Void)? // 登录过期，需提示重新登录

    public init(http: HttpSession) {
        self.http = http
        self.tickets = TicketService(http: http)
        self.order = OrderService(http: http)
        self.orderQuery = OrderQueryService(http: http)
        self.waitlist = WaitlistService(http: http)
        wireLogging()
    }
    private func wireLogging() {
        http.logger = { [weak self] level, text, detail in
            Task { @MainActor in self?.log(level, text, detail) }
        }
        tickets.logger = http.logger
        order.logger = http.logger
    }

    /// NET 日志的最小写盘间隔（秒）。
    ///
    /// 实测：20ms 轮询会产出 **997 次/20 秒** 的请求，
    /// 每次一条 [NET] 行 = 20.7 MB/小时、497 MB/天。
    /// 而 NET 行在抢票场景里信息价值很低（同一端点反复刷），
    /// 真正要看的是 INFO/WARN/ERROR。
    ///
    /// 因此：NET 行只在「距上一条 NET ≥ netLogMinInterval」时落盘，
    /// 被压掉的条数定期汇总成一条，不丢事实。
    private var lastNetLogAt: Date = .distantPast
    private var suppressedNetCount = 0
    public var netLogMinInterval: TimeInterval = 2.0

    public func log(_ level: LogLevel, _ text: String, _ detail: String? = nil) {
        if level == .net {
            let now = Date()
            if now.timeIntervalSince(lastNetLogAt) < netLogMinInterval {
                suppressedNetCount += 1
                return
            }
            // 到点写一条，并附上期间被压掉的条数
            var summary = text
            if suppressedNetCount > 0 {
                summary += "（另有 \(suppressedNetCount) 条请求已省略）"
                suppressedNetCount = 0
            }
            lastNetLogAt = now
            let entry = LogEntry(level: .net, text: summary, detail: detail)
            logs.append(entry)
            Store.shared.appendLog(entry)
            if logs.count > 2000 { logs.removeFirst(logs.count - 2000) }
            return
        }

        let entry = LogEntry(level: level, text: text, detail: detail)
        logs.append(entry)
        Store.shared.appendLog(entry)
        if logs.count > 2000 { logs.removeFirst(logs.count - 2000) }
    }

    // MARK: 任务管理

    public func addTask(_ t: GrabTask) {
        tasks.append(t)
        let seats = t.seats.map(\.displayName).joined(separator: "/")
        let pax = t.passengers.map(\.name).joined(separator: "、")
        log(.info, "新增任务: \(t.name)  席别=\(seats)  乘客=\(pax.isEmpty ? "未选" : pax)")
        if t.passengers.isEmpty {
            log(.warn, "该任务没有乘客，请先在左侧账号卡片勾选乘客")
        }
    }

    public func removeTask(id: UUID) {
        stopTask(id: id)
        tasks.removeAll { $0.id == id }
    }

    public func update(_ t: GrabTask) {
        if let i = tasks.firstIndex(where: { $0.id == t.id }) { tasks[i] = t }
    }

    // MARK: 启动 / 停止

    public func startAll() {
        guard !running else { return }
        running = true
        SleepBlocker.shared.start()
        for t in tasks where t.isEnabled {
            startTask(id: t.id)
        }
        if loops.isEmpty {
            if tasks.isEmpty {
                log(.warn, "还没有抢票任务，先在「车票查询」里点车次右侧的 + 建任务")
            } else {
                log(.warn, "所有任务都已停用，请在「抢票任务」里打开开关")
            }
        }
    }

    public func stopAll(reason: String = "手动停止") {
        for (_, task) in loops { task.cancel() }
        loops.removeAll()
        running = false
        SleepBlocker.shared.stop()
        for i in tasks.indices where tasks[i].status == .running {
            tasks[i].status = .stopped
        }
        log(.info, "已停止: \(reason)")
    }

    public func stopTask(id: UUID) {
        loops[id]?.cancel()
        loops[id] = nil
        if let i = tasks.firstIndex(where: { $0.id == id }) {
            if tasks[i].status == .running { tasks[i].status = .stopped }
        }
    }

    /// 启动单个任务。
    ///
    /// 之前任务行的播放按钮调的是 startAll()，点一个任务会把所有
    /// 已启用任务一起拉起来，用户以为只开了一个。
    public func startTask(id: UUID) {
        guard loops[id] == nil,
              let idx = tasks.firstIndex(where: { $0.id == id }) else { return }
        // 单独启动一个任务时，也要把全局运行态和防休眠打开，
        // 否则「只开一个任务」的路径下 running 一直是 false，
        // 界面显示与 stopAll 的行为都会不一致。
        if !running {
            running = true
            SleepBlocker.shared.start()
        }
        tasks[idx].status = .running
        let snapshot = tasks[idx]

        loops[id] = Task { [weak self] in
            guard let self else { return }
            await self.runLoop(taskId: id, snapshot: snapshot)
        }
    }

    // MARK: 轮询主循环

    private func runLoop(taskId: UUID, snapshot t: GrabTask) async {
        // 定时开抢：等服务器时间的预定时刻。
        //
        // 原版实测（VM 日志 10:44:58.2 触发、10:44:59.4 完成）：
        // 「到点即查、查即下单」，不是提前高频轮询。
        // 所以这里只要把触发时刻对准，剩下的交给正常流程。
        if let start = t.scheduledStart {
            // 用服务器时间偏移换算成本机时钟的等效时刻
            let offset = TimeSync.shared.offset
            // 触发时刻 = 起售时刻 − 提前量。
            //
            // 「单次请求」必须落在起售之后，但这里是**持续轮询**：
            // 提前进入轮询的价值在于用一串请求覆盖放票瞬间
            // （12306 放票有几十到几百毫秒抖动，单发一次很容易错过）。
            // 提前 30s 约等于 60~600 次尝试，命中率远高于掐秒单发。
            let fireLocal = start.addingTimeInterval(-t.leadSeconds)
                                  .addingTimeInterval(-offset)
            let wait = fireLocal.timeIntervalSinceNow

            if let i = tasks.firstIndex(where: { $0.id == taskId }) {
                tasks[i].lastMessage = wait > 0
                    ? "定时 \(Self.hhmmss(start)) 开抢，倒计时 \(ScheduleTimer.countdown(wait))"
                    : "定时时刻已过，立即开抢"
            }

            if wait > 0 {
                log(.info, "⏰ 任务「\(t.name)」定时 \(Self.hhmmss(start))，"
                          + "倒计时 \(ScheduleTimer.countdown(wait))"
                          + (t.leadSeconds > 0 ? "（提前 \(String(format: "%.0f", t.leadSeconds))s 进入轮询）" : ""))

                let ok = await ScheduleTimer.wait(
                    until: fireLocal,
                    warmupAt: max(2.0, t.warmupSeconds),
                    onTick: { remain in
                        if let i = self.tasks.firstIndex(where: { $0.id == taskId }) {
                            self.tasks[i].lastMessage =
                                "定时 \(Self.hhmmss(start)) 开抢，倒计时 \(ScheduleTimer.countdown(remain))"
                        }
                    },
                    onWarmup: {
                        // 预热：提前把会话/连接准备好，避免开抢瞬间吃握手延迟
                        Task { [weak self] in
                            guard let self else { return }
                            self.log(.info, "预热会话，准备开抢")
                            _ = try? await self.tickets.query(t.condition)
                        }
                    })

                if !ok { return }
                log(.info, "⏰ 定时到达，立即开抢")
            }
        }

        var attempt = 0
        log(.info, "▶ 任务「\(t.name)」开始轮询，间隔 \(Self.fmtInterval(t.interval))")

        // ── 固定周期调度 ──
        //
        // 之前是「查询结束 → sleep(interval)」，实际周期 = 查询耗时 + interval。
        // 实测：设 20ms 实际跑 48ms（慢 2.4 倍）、设 100ms 实际 129ms。
        // 间隔越短偏差越大，用户勾了 20ms 却看到只有 21 次/秒，这就是
        // 「勾选间隔与实际不一致」的来源。
        //
        // 改成按绝对时间点推进：nextAt 每轮 += interval，
        // 查询慢时自动贴住不放（max），不会累积补跑。
        var nextAt = Date()
        var lastRoundStart = Date()
        var pendingPeriods: [Double] = []
        var lastPeriodPublish = Date.distantPast

        // 尝试次数在内部保持精确，但**界面最多每 150ms 刷新一次**。
        // 20ms 轮询时如果每轮都写 @Published，SwiftUI 每秒要重建 50 次任务列表，
        // 点击、展开这些交互就会被拖慢。
        var lastAttemptPublish = Date.distantPast

        while !Task.isCancelled {
            // 每轮都读一次实时任务，而不是用启动时的快照。
            //
            // 否则用户在任务运行中改「修改间隔」「席别」「乘客」「筛选条件」
            // 全部不生效——必须停下来重开才行，这是实际反馈过的 bug。
            // 任务被删除 / 关闭 / 手动停止时也在这里及时退出。
            guard let live = tasks.first(where: { $0.id == taskId }) else { return }
            if live.status != .running { return }
            if !live.isEnabled {
                log(.info, "任务「\(live.name)」已关闭，停止轮询")
                return
            }

            // 对齐到本拍起点。若上一轮查询已经超时，nextAt 落在过去，
            // 这里会立刻返回，靠下面的 max() 把它拉回当前时间，不补跑。
            let now = Date()
            if nextAt > now {
                let wait = nextAt.timeIntervalSince(now)
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            }
            if Task.isCancelled { return }

            let roundStart = Date()
            attempt += 1
            if Date().timeIntervalSince(lastAttemptPublish) >= 0.15 {
                lastAttemptPublish = Date()
                if let i = tasks.firstIndex(where: { $0.id == taskId }) {
                    tasks[i].attempts = attempt
                }
            }

            if live.maxAttempts > 0 && attempt > live.maxAttempts {
                finish(taskId, status: .stopped, msg: "达到最大尝试次数 \(live.maxAttempts)")
                return
            }

            do {
                let all = try await tickets.query(live.condition)
                let filtered = TicketService.filter(all, by: live.condition)

                // 候选车次：车次号 + 站点区间双重校验。
                //
                // 12306 里同一车次号会出现多条不同区间的记录，例如
                //   G6177  陆丰 → 广州南  19:40
                //   G6177  汕尾 → 广州南  19:55
                // 只按车次号限定会把两条都算成候选，bestCandidate 取到第一条
                // 就会下错站的票。必须按任务条件里的出发/到达站再筛一遍。
                let candidates = filtered.filter { tr in
                    if !live.trains.isEmpty && !live.trains.contains(tr.trainCode) { return false }
                    return TicketService.trainInScope(tr, live)
                }

                if let hit = bestCandidate(from: candidates, task: live) {
                    log(.info, "🎯 命中 \(hit.train.trainCode) \(hit.seat.type.displayName) 余票 \(hit.seat.text)")
                    if live.autoSubmit {
                        let ok = await tryOrder(hit.train, seat: hit.seat, task: live)
                        if ok { return }
                        log(.warn, "下单未成功，继续轮询")
                    } else {
                        lastHit = "\(hit.train.trainCode) \(hit.seat.type.displayName) \(hit.seat.text)"
                        log(.info, "命中（未开启自动提交）")
                        markHit(taskId, msg: "命中 \(hit.train.trainCode)")
                        return
                    }
                } else if live.waitlistWhenSoldOut {
                    // 无票且开启了候补。
                    //
                    // 必须只在**任务指定的席别**里找可候补项：
                    // 之前取 `seats.first(where: isSeatLike)` 会拿到商务座/一等座，
                    // 用户要二等座却提交了别的席别的候补单。
                    if let hit = bestWaitlistCandidate(from: candidates, task: live) {
                        log(.info, "候补候选 \(hit.train.trainCode) \(hit.seat.type.displayName)")
                        let ok = await tryWaitlist(hit.train, seat: hit.seat.type, task: live)
                        if ok { return }
                    } else if attempt % 10 == 1 {
                        log(.info, "第 \(attempt) 轮：\(candidates.count) 趟符合条件，暂无可候补车次")
                    }
                } else if attempt % 10 == 1 {
                    log(.info, "第 \(attempt) 轮：\(candidates.count) 趟符合条件，暂无符合余票")
                }
            } catch {
                let msg = error.localizedDescription
                // 网络层 cancelled / 超时通常意味着被限流：退避一会儿再试，
                // 继续高频重试只会让封禁时间更长。
                if msg.contains("cancelled") || msg.contains("超时") || msg.contains("timeout") {
                    let wait = min(30.0, max(2.0, live.interval * 4))
                    log(.warn, "疑似被限流，退避 \(Int(wait))s 后重试")
                    try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                    continue
                }
                if error.isSessionExpired {
                    log(.error, "登录已过期，停止所有任务")
                    notifier?.notify(title: "需要重新登录",
                                     body: "12306 登录状态已失效，请重新扫码登录")
                    onSessionExpired?()
                    stopAll(reason: "登录已过期")
                    return
                }
                if msg.contains("风控") || msg.contains("限流") {
                    // 被限流时拉长等待，避免持续撞墙导致封禁时间被反复延长
                    let wait = max(60, http.blockedRemaining)
                    log(.warn, "限流中，暂停 \(wait)s")
                    try? await Task.sleep(nanoseconds: UInt64(wait) * 1_000_000_000)
                    continue
                }
                log(.error, "查询失败: \(msg)")
            }

            // 记录**真实周期**：相邻两次轮询起点之差。
            //
            // 之前记的是「本轮查询耗时」，不含间隔，所以界面算出来的
            // 实测频率是错的（会显示成 40+ 次/秒，与实际严重不符）。
            // 周期样本攒在本地，每 500ms 才写一次 @Published。
            // 20ms 轮询时若每轮都写，SwiftUI 每秒重绘 50 次任务列表，
            // 点击/展开会明显卡顿（和 attempts 节流同一个原因）。
            let period = roundStart.timeIntervalSince(lastRoundStart)
            lastRoundStart = roundStart
            pendingPeriods.append(period)
            if pendingPeriods.count > 20 { pendingPeriods.removeFirst(pendingPeriods.count - 20) }
            if Date().timeIntervalSince(lastPeriodPublish) >= 0.5 {
                lastPeriodPublish = Date()
                if let i = tasks.firstIndex(where: { $0.id == taskId }) {
                    tasks[i].recentPeriods = pendingPeriods
                }
            }

            // 推进到下一拍。查询比间隔慢时贴住当前时间，避免补跑风暴。
            let step = max(live.interval, GrabTask.minInterval)
            nextAt = max(nextAt.addingTimeInterval(step), Date())
        }
    }

    /// 按席别优先级挑一个可下手的车次
    private func bestCandidate(from trains: [TrainResult], task: GrabTask)
        -> (train: TrainResult, seat: SeatAvailability)? {
        for train in trains where train.canWebBuy == "Y" {
            // 最后一道闸：站点对不上就绝不提交，宁可这轮放过
            if !TicketService.trainInScope(train, task) { continue }
            for want in task.seats {
                guard let s = train.seat(want), s.isAvailable else { continue }
                // 无座需要显式勾选
                if want == .wz && !task.seats.contains(.wz) { continue }
                return (train, s)
            }
        }
        return nil
    }

    // MARK: 下单

    /// 提交候补。成功返回 true 并停止任务。
    /// 提交候补。
    ///
    /// 严格按抓包实测的 8 步顺序（2026-12-07 01:19:39–42 那次成功候补）：
    ///   1 afterNate/chechFace          预检，该席别无票才允许
    ///   2 afterNate/submitOrderRequest 登记候补订单
    ///   3 afterNate/passengerInitApi   乘客上限/截止时间
    ///   4 afterNate/getQueueNum        当前排队人数
    ///   5 afterNate/querySuccessRate   候补成功率
    ///   6 afterNate/confirmHB          真正提交，返回 trace_id
    ///   7 afterNateOrder/queryQueue    轮询取 reserve_no（候补单号）
    ///   8 afterNatePay/payOrderInit    取支付地址
    /// 在任务指定的席别里挑一个可候补的（该席别无票且车次可订）
    private func bestWaitlistCandidate(from trains: [TrainResult], task: GrabTask)
        -> (train: TrainResult, seat: SeatAvailability)? {
        for train in trains where train.canWebBuy == "Y" {
            // 与正常下单路径同一套站点判定（含 pinned / 同城回退），
            // 否则候补会因「北京 ≠ 北京南」永远不命中。
            if !TicketService.trainInScope(train, task) { continue }
            for type in task.seats {
                guard let s = train.seat(type), s.canWaitlist(trainCanBuy: true) else { continue }
                return (train, s)
            }
        }
        return nil
    }

    private func tryWaitlist(_ train: TrainResult, seat: SeatType, task: GrabTask) async -> Bool {
        guard !isOrdering else { return false }
        guard !task.passengers.isEmpty else {
            // 缺乘客是配置问题，重试多少次都不会成功。
            // 直接停掉任务并提示，避免高频空转打接口。
            log(.error, "候补需要乘客：请先在左侧勾选乘客，再启动任务")
            Notifier.shared.notify(title: "任务已停止",
                                   body: "该任务没有勾选乘客，无法提交候补")
            finish(task.id, status: .stopped, msg: "缺少乘客，请勾选后重试")
            return true     // 视为已处理，不再进入下一轮
        }
        isOrdering = true
        defer { isOrdering = false }

        let date = task.condition.dateString
        let tag = "\(train.trainCode) \(seat.displayName)"

        do {
            // ── 1. 预检
            try await waitlist.checkFace(train: train, seat: seat, date: date)

            // ── 2. 登记候补订单
            _ = try await waitlist.submit(train: train, seat: seat, date: date)
            log(.info, "候补[1/8] 订单已登记 \(tag)")

            // ── 3. 乘客初始化
            try await waitlist.passengerInit()

            // ── 4. 排队人数
            if let n = (try? await waitlist.queueNum(train: train, seat: seat)) ?? nil {
                log(.info, "候补[2/8] 当前排队 \(n) 人")
            }

            // ── 5. 成功率
            let paxNum = max(1, task.passengers.count)
            var rateText = ""
            if let r = (try? await waitlist.successRate(passengerNum: paxNum)) ?? nil {
                rateText = "，成功率 \(r)%"
                log(.info, "候补[3/8] 成功率 \(r)%")
            }

            // ── 6. 提交候补
            let hb = try await waitlist.confirmHB(
                train: train, seat: seat, date: date,
                startTime: train.startTime,
                passengers: task.passengers,
                purposeCode: task.condition.purposeCode)
            log(.info, "候补[4/8] 已提交 trace=\(hb.traceId.prefix(20))…")

            // ── 7. 轮询取候补单号（最多 10 次，每次 1.5s）
            var reserveNo = ""
            for i in 1...10 {
                if Task.isCancelled { return false }
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                if let r = try? await waitlist.queryReserve(traceId: hb.traceId),
                   r.success, !r.reserveNo.isEmpty {
                    reserveNo = r.reserveNo
                    log(.info, "候补[5/8] 候补单号 \(reserveNo)（第 \(i) 次轮询）")
                    break
                }
            }

            if reserveNo.isEmpty {
                // 提交成功但还没拿到单号：不算失败，告知用户去 12306 查看
                log(.warn, "候补已提交但暂未拿到候补单号，请到 12306 候补订单页查看")
                markHit(task.id, msg: "候补已提交 \(tag)，待 12306 确认")
                Notifier.shared.notify(title: "候补已提交",
                                       body: "\(tag)\(rateText)。请到 12306 查看候补单")
            } else {
                log(.info, "🎫 候补成功 \(tag) 单号 \(reserveNo)\(rateText)")
                markHit(task.id, msg: "候补 \(reserveNo) \(tag)")
                SoundPlayer.shared.alert()
                Notifier.shared.notify(title: "候补已提交",
                                       body: "\(tag)\n候补单号 \(reserveNo)\(rateText)")
                // ── 8. 取支付地址
                if let pay = (try? await waitlist.payOrderInit(reserveNo: reserveNo)) ?? nil {
                    log(.info, "候补[6/8] 支付地址已获取，请在 12306 完成预付")
                    lastHit = "\(tag) 候补单 \(reserveNo)"
                    _ = pay
                }
            }

            stopAll(reason: "候补已提交")
            onAutoStop?()
            return true

        } catch {
            let msg = error.localizedDescription
            if error.isSessionExpired {
                onSessionExpired?()
                stopAll(reason: "登录已过期")
                return false
            }
            if msg.contains("还有票") {
                log(.info, "该席别已放票，转去直接下单")
                return false
            }
            let outcome = OrderOutcome.classify(msg)
            log(outcome.shouldContinue ? .warn : .error, "候补失败：\(msg)")
            return false
        }
    }

    private func tryOrder(_ train: TrainResult, seat: SeatAvailability, task: GrabTask) async -> Bool {
        guard !isOrdering else {
            log(.info, "已有下单流程在进行，跳过本次")
            return false
        }

        // 乘客数与上限：12306 单订单最多 5 人，超了必被拒。
        let paxCount = task.passengers.count
        guard paxCount > 0 else {
            log(.error, "任务没有乘客，请先勾选乘客")
            return false
        }
        guard paxCount <= GrabTask.maxPassengersPerOrder else {
            log(.error, "乘客 \(paxCount) 人超过单订单上限 "
                        + "\(GrabTask.maxPassengersPerOrder) 人，请拆成多个任务")
            return false
        }

        // 余票数必须够所有人。
        // 之前只判断 isAvailable（有票），没有比数量：
        // 「余票 3 张、勾了 5 人」会一路走到服务端被拒，
        // 白打 4 个接口才失败。
        if let n = seat.count, n < paxCount {
            log(.info, "余票 \(n) 张 < 乘客 \(paxCount) 人，本轮跳过")
            return false
        }

        isOrdering = true
        defer { isOrdering = false }

        // 下单前先确认没有未完成订单。
        // 12306 对同一乘车人只允许一个未完成订单，存在时占座会全部失败
        // （表现为 checkOrderInfo 或 getQueueCount 被拒，很难定位）。
        if await orderQuery.hasNoComplete() {
            log(.error, "检测到未完成订单，暂停抢票")
            Notifier.shared.notify(title: "有未完成订单",
                                   body: "请到 12306 支付或取消未完成订单后再抢票")
            stopAll(reason: "存在未完成订单")
            return false
        }

        do {
            let res = try await order.placeOrder(
                train: train, seat: seat.type,
                passengers: task.passengers, cond: task.condition,
                onProgress: { [weak self] prog in
                    // 把下单进度实时投到任务行上。
                    //
                    // 实测一次成功下单：命中后 1 秒占座成功，之后
                    // 12306 服务端排队 10 秒。这 10 秒里如果界面不动，
                    // 用户会以为程序卡死——「体感过了很久才弹出通知」
                    // 就是这么来的。
                    guard let self else { return }
                    let text = "\(train.trainCode) \(seat.type.displayName) · \(prog.text)"
                    if let i = self.tasks.firstIndex(where: { $0.id == task.id }) {
                        self.tasks[i].lastMessage = text
                    }
                    // 排队状态同时上报，界面可做更醒目的提示
                    self.onOrderProgress?(prog)
                })

            if res.success, let oid = res.orderId {
                lastHit = "\(train.trainCode) 订单 \(oid)"
                markHit(task.id, msg: "抢票成功 订单 \(oid)")
                SoundPlayer.shared.alert()
                Notifier.shared.notify(title: "抢票成功",
                                       body: "\(train.trainCode) \(seat.type.displayName) 订单 \(oid)")
                onSuccess?(task, train, seat.type, oid)
                stopAll(reason: "已抢到票，自动停止")
                onAutoStop?()
                return true
            } else {
                log(.warn, "下单未拿到订单号: \(res.message)")
                return false
            }
        } catch {
            let outcome = OrderOutcome.classify(error.localizedDescription)
            log(outcome.shouldContinue ? .warn : .error,
                "下单结果：\(outcome.userMessage)（\(error.localizedDescription)）")

            switch outcome {
            case .session:
                Notifier.shared.notify(title: "需要重新登录",
                                       body: "12306 登录状态已失效，请重新扫码登录")
                onSessionExpired?()
                stopAll(reason: "登录已过期")
            case .dupOrder:
                Notifier.shared.notify(title: "有未完成订单",
                                       body: "请到 12306 处理未完成订单后再抢票")
                stopAll(reason: "存在未完成订单")
            case .verify:
                Notifier.shared.notify(title: "需要验证",
                                       body: "12306 要求验证码或滑块，请手动处理")
                stopAll(reason: "需要验证码")
            case .noSeat:
                // 从候选席别中移除，避免一直撞同一堵墙
                if let i = tasks.firstIndex(where: { $0.id == task.id }),
                   tasks[i].seats.count > 1 {
                    tasks[i].seats.removeAll { $0 == seat.type }
                    log(.info, "已移除不可售席别 \(seat.type.displayName)，剩余：\(tasks[i].displaySeats)")
                }
            case .queueFull, .transient, .unknown, .soldOut:
                break
            }
            return false
        }
    }

    /// 格式化轮询间隔：小于 1 秒显示毫秒
    public static func fmtInterval(_ s: TimeInterval) -> String {
        if s < 1 { return "\(Int((s * 1000).rounded()))ms" }
        if s == s.rounded() { return "\(Int(s))s" }
        return String(format: "%.1fs", s)
    }

    public static func hhmmss(_ d: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        f.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        return f.string(from: d)
    }

    public static func hhmm(_ d: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm:ss"
        return f.string(from: d)
    }

    private func markHit(_ taskId: UUID, msg: String) {
        if let i = tasks.firstIndex(where: { $0.id == taskId }) {
            tasks[i].status = .success
            tasks[i].lastMessage = msg
        }
    }

    /// 把节流掉的最终尝试次数补写到界面
    public func flushAttempts(_ taskId: UUID, _ n: Int) {
        if let i = tasks.firstIndex(where: { $0.id == taskId }) {
            tasks[i].attempts = n
        }
    }

    private func finish(_ taskId: UUID, status: TaskStatus, msg: String) {
        if let i = tasks.firstIndex(where: { $0.id == taskId }) {
            tasks[i].status = status
            tasks[i].lastMessage = msg
        }
        loops[taskId] = nil
        if loops.isEmpty {
            running = false
            SleepBlocker.shared.stop()
        }
        log(.info, msg)
    }
}
