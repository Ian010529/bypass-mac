import SwiftUI
import BypassService
import BypassNet
import BypassDomain

/// 抢票任务。
///
/// 视觉与查询页一致：无卡片边框、大留白、靠字号分层。
/// 每个任务是一行，点开才显示详细参数。
struct TasksView: View {
    @EnvironmentObject var app: AppState
    /// AppState 只是持有 engine，本身不会因 tasks 变化而发布。
    /// 必须单独观察 engine，否则新建/删除任务时列表不刷新。
    @ObservedObject var engine: GrabEngine

    /// 正在编辑席别的任务（nil = 未打开）。
    /// 提升到顶层是为了用 overlay 而不是 popover：任务行每秒都在更新
    /// lastMessage，行视图频繁重绘会让 popover 立即消失。
    @State private var seatEditTask: GrabTask?

    var body: some View {
        VStack(spacing: 0) {
            header
            Hairline()
            if app.engine.tasks.isEmpty {
                EmptyState(
                    icon: "bolt.horizontal",
                    title: "还没有抢票任务",
                    hint: "在车票查询页，把鼠标移到车次上，点「+ 抢」即可创建",
                    action: { app.selection = .query },
                    actionTitle: "去查询"
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(app.engine.tasks) { t in
                            TaskRow(engine: engine, taskId: t.id, task: t,
                                    onEditSeats: { seatEditTask = t })
                            if t.id != app.engine.tasks.last?.id {
                                Hairline().padding(.horizontal, DS.Space.xl)
                            }
                        }
                    }
                    .padding(.bottom, DS.Space.xl)
                }
            }
        }
        // 席别编辑：顶层 overlay，不随任务行重绘而消失
        .overlay {
            if let t = seatEditTask {
                SeatEditorSheet(task: t) {
                    seatEditTask = nil
                }
            }
        }
        .animation(DS.Motion.quick, value: seatEditTask?.id)
        .background(DS.Palette.canvas)
    }

    private var header: some View {
        HStack(spacing: DS.Space.m) {
            if app.engine.tasks.isEmpty {
                Text("任务")
                    .font(DS.Font.caption)
                    .foregroundStyle(DS.Palette.tertiary)
            } else {
                let running = app.engine.tasks.filter { $0.status == .running }.count
                Text("\(app.engine.tasks.count) 个任务")
                    .font(DS.Font.caption)
                    .foregroundStyle(DS.Palette.secondary)
                if running > 0 {
                    HStack(spacing: 4) {
                        StatusDot(kind: .warning)
                        Text("\(running) 个运行中")
                            .font(DS.Font.caption)
                            .foregroundStyle(.orange)
                    }
                }
            }

            Spacer()

            Button {
                app.startGrab()
            } label: {
                Label("开始全部", systemImage: "play.fill")
            }
            .buttonStyle(QuietButtonStyle(prominent: !app.engine.running && !app.engine.tasks.isEmpty))
            .disabled(app.engine.running || app.engine.tasks.isEmpty)

            Button {
                app.engine.stopAll()
            } label: {
                Text("停止")
            }
            .buttonStyle(QuietButtonStyle())
            .disabled(!app.engine.running)
        }
        .padding(.horizontal, DS.Space.xl)
        .frame(height: 44)
    }
}

// MARK: - 单条任务

struct TaskRow: View {
    @EnvironmentObject var app: AppState
    @ObservedObject var engine: GrabEngine
    let taskId: UUID
    /// 由父视图直接传入，省去每帧在 engine.tasks 里按 id 查找。
    let task: GrabTask
    /// 请求编辑席别（由父视图用顶层 overlay 呈现）
    var onEditSeats: (() -> Void)? = nil

    /// 有状态消息时默认展开，让用户一眼看到成败原因
    @State private var expanded: Bool? = nil
    @State private var hovered = false

    /// 间隔的 tooltip：把「设定值 / 节流值 / 实测值」都说清楚
    static func intervalHelp(_ t: GrabTask, app: AppState) -> String {
        var lines = ["设定 \(IntervalFormat.label(t.interval))"]
        let eff = app.effectiveInterval(t)
        if eff > t.interval + 0.0001 {
            lines.append("受全局节流限制，最快 \(IntervalFormat.label(eff))")
            lines.append("可在「设置 → 高速轮询」放开")
        }
        if let p = t.measuredPeriod {
            lines.append("实测周期 \(IntervalFormat.label(p))")
        }
        return lines.joined(separator: "\n")
    }

    /// 实测频率是否与设定接近（接近则用灰色，偏离则标橙提醒）
    static func rateMatches(_ t: GrabTask, _ rate: Double) -> Bool {
        guard let p = t.measuredPeriod else { return true }
        return abs(p - t.interval) <= max(0.03, t.interval * 0.5)
    }

    private func isExpanded(_ t: GrabTask) -> Bool {
        expanded ?? (t.status == .success || t.status == .failed)
    }

    /// 统一展开/收起入口：整行点击与箭头按钮共用同一逻辑，
    /// 保证两条路径行为一致，也不会出现动画各走一套。
    private func toggleExpand(_ t: GrabTask) {
        withAnimation(DS.Motion.standard) {
            expanded = !isExpanded(t)
        }
    }

    var body: some View { content(task) }

    private func content(_ t: GrabTask) -> some View {
        let success = t.status == .success
        return VStack(spacing: 0) {
            // 主行
            HStack(spacing: DS.Space.m) {
                StatusDot(kind: dot(for: t.status))

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: DS.Space.s) {
                        Text(t.name)
                            .font(DS.Font.bodyStrong)
                            .foregroundStyle(success ? .green : DS.Palette.primary)
                        if success {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 10))
                                .foregroundStyle(.green)
                        }
                    }
                    Text(subtitle(t))
                        .font(DS.Font.caption)
                        .foregroundStyle(DS.Palette.tertiary)
                        .lineLimit(1)

                    // 下单进行中：折叠态也显示实时进度。
                    //
                    // 之前进度只放在展开区，而排队要 10 秒左右，
                    // 折叠时界面完全静止 → 用户以为卡死。
                    // 这里用带脉冲圆点的浅色条常显。
                    if isOrdering(t) {
                        HStack(spacing: 4) {
                            ProgressView()
                                .controlSize(.mini)
                                .scaleEffect(0.6)
                                .frame(width: 10, height: 10)
                            Text(t.lastMessage)
                                .font(.system(size: 10))
                                .foregroundStyle(Color.orange)
                                .lineLimit(1)
                        }
                        .transition(.opacity)
                    }
                }

                Spacer(minLength: DS.Space.m)

                // 尝试次数
                if t.attempts > 0 {
                    Text("\(t.attempts) 次")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(DS.Palette.tertiary)
                }

                // 间隔：显示**实测**周期，没有样本才退回设定值。
                // 用户反馈「勾的间隔跟实际跑的不一致」，与其展示设定值，
                // 不如把跑出来的真实周期摆在最显眼处。
                Text(IntervalControl.label(t.measuredPeriod ?? app.effectiveInterval(t)))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(DS.Palette.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 4)
                        .fill(app.intervalIsClamped(t)
                              ? Color.orange.opacity(0.12)
                              : DS.Palette.primary.opacity(0.05)))
                    .help(TaskRow.intervalHelp(t, app: app))

                // 启停
                Button {
                    if t.status == .running {
                        app.engine.stopTask(id: t.id)
                    } else {
                        var n = t; n.isEnabled = true
                        app.engine.update(n)
                        app.engine.startTask(id: t.id)
                    }
                } label: {
                    Image(systemName: t.status == .running ? "pause.fill" : "play.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(DS.Palette.secondary)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(DS.Palette.primary.opacity(0.06)))
                }
                .buttonStyle(.plain)
                .help(t.status == .running ? "暂停此任务" : "启动此任务")

                // 展开
                Button {
                    toggleExpand(t)
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(DS.Palette.tertiary)
                        .rotationEffect(.degrees(isExpanded(t) ? 180 : 0))
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, DS.Space.xl)
            .padding(.vertical, DS.Space.m)
            .background(hovered ? DS.Palette.hover : .clear)
            .animation(DS.Motion.quick, value: hovered)
            .contentShape(Rectangle())
            .onHover { hovered = $0 }
            // 整行可点：按钮会先吃掉自己的点击，其余区域落到这里。
            .onTapGesture { toggleExpand(t) }
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { toggleExpand(t) }

            // 展开区
            if isExpanded(t) {
                VStack(alignment: .leading, spacing: DS.Space.m) {
                    if !t.lastMessage.isEmpty {
                        HStack(spacing: DS.Space.xs) {
                            Image(systemName: success ? "checkmark.circle" : "info.circle")
                                .font(.system(size: 10))
                            Text(t.lastMessage)
                                .font(DS.Font.caption)
                                .textSelection(.enabled)
                        }
                        .foregroundStyle(success ? .green : DS.Palette.secondary)
                    }

                    // 席别可改：建任务时选错了、或想加一个席别，
                    // 不用删掉重建（重建会丢已跑的尝试次数与定时设置）。
                    HStack(spacing: DS.Space.s) {
                        QuietLabel(text: "席别")
                        Button {
                            onEditSeats?()
                        } label: {
                            HStack(spacing: 3) {
                                Text(t.displaySeats)
                                    .font(DS.Font.caption)
                                    .foregroundStyle(DS.Palette.primary)
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 7, weight: .bold))
                                    .foregroundStyle(DS.Palette.tertiary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                    detailRow("乘客", t.passengers.isEmpty
                              ? "未选择"
                              : t.passengers.map(\.name).joined(separator: "、"))
                    detailRow("车次", t.trains.isEmpty ? "任意车次" : t.trains.joined(separator: "、"))

                    // 定时开抢
                    ScheduleControl(task: t)

                    // 轮询间隔调整
                    HStack(spacing: DS.Space.s) {
                        QuietLabel(text: "轮询间隔")
                        IntervalControl(task: t)
                    }

                    HStack(spacing: DS.Space.l) {
                        Toggle("命中即下单", isOn: Binding(
                            get: { t.autoSubmit },
                            set: { v in var n = t; n.autoSubmit = v; app.engine.update(n) }))
                            .toggleStyle(.checkbox)
                            .font(DS.Font.caption)

                        Toggle("无票时自动候补", isOn: Binding(
                            get: { t.waitlistWhenSoldOut },
                            set: { v in var n = t; n.waitlistWhenSoldOut = v; app.engine.update(n) }))
                            .toggleStyle(.checkbox)
                            .font(DS.Font.caption)
                    }

                    HStack {
                        Spacer()
                        Button(role: .destructive) {
                            app.engine.removeTask(id: t.id)
                        } label: {
                            Label("删除任务", systemImage: "trash")
                                .font(DS.Font.caption)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(DS.Palette.tertiary)
                    }
                }
                .padding(.horizontal, DS.Space.xl)
                .padding(.leading, 18)
                .padding(.bottom, DS.Space.m)
            }
        }
    }

    /// 是否正在下单流程里（占座/排队/确认）。
    /// 这些状态下的 lastMessage 由 OrderProgress 写入，带固定前缀。
    private func isOrdering(_ t: GrabTask) -> Bool {
        guard t.status == .running else { return false }
        let m = t.lastMessage
        return m.contains("正在提交订单") || m.contains("准备下单页")
            || m.contains("校验乘客") || m.contains("已排队第")
            || m.contains("正在占座") || m.contains("排队中")
            || m.contains("正在确认出票")
    }

    private func subtitle(_ t: GrabTask) -> String {
        var parts: [String] = []
        parts.append(t.condition.dateString)
        if let f = t.condition.fromStation?.name, let to = t.condition.toStation?.name {
            parts.append("\(f) → \(to)")
        }
        parts.append("\(t.passengers.count) 人")
        return parts.joined(separator: " · ")
    }

    private func detailRow(_ k: String, _ v: String) -> some View {
        HStack(spacing: DS.Space.m) {
            QuietLabel(text: k)
                .frame(width: 56, alignment: .leading)
            Text(v)
                .font(DS.Font.caption)
                .foregroundStyle(DS.Palette.secondary)
                .textSelection(.enabled)
        }
    }

    private func dot(for s: TaskStatus) -> StatusDot.Kind {
        switch s {
        case .running: return .active
        case .success: return .success
        case .failed:  return .error
        case .stopped: return .idle
        case .idle:    return .idle
        }
    }
}

// MARK: - 轮询间隔

/// 轮询间隔：预设 + 精确输入，支持 10ms ~ 60s
struct IntervalControl: View {
    @EnvironmentObject var app: AppState
    let task: GrabTask

    @State private var text = ""
    @FocusState private var focused: Bool

    /// 预设。快的三档用于放票瞬间抢；慢的档位用于长时间挂机。
    private let presets: [TimeInterval] = [0.02, 0.05, 0.1, 0.25, 0.5, 1, 2]

    var body: some View {
        HStack(spacing: 3) {
            ForEach(presets, id: \.self) { p in
                let on = abs(task.interval - p) < 0.0001
                Button(Self.label(p)) { apply(p) }
                    .buttonStyle(.plain)
                    .font(.system(size: 9, weight: .medium))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 4)
                        .fill(on
                              ? DS.Palette.accent.opacity(0.14)
                              : DS.Palette.primary.opacity(0.05)))
                    .foregroundStyle(on ? DS.Palette.accent : DS.Palette.secondary)
            }

            // 输入框用虚线边框，与左侧实心预设按钮区分开
            HStack(spacing: 2) {
                Image(systemName: "pencil")
                    .font(.system(size: 7))
                    .foregroundStyle(DS.Palette.tertiary)
                TextField("", text: $text)
                    .textFieldStyle(.plain)
                    .font(.system(size: 9, design: .monospaced))
                    .multilineTextAlignment(.center)
                    .frame(width: 38)
                    .focused($focused)
                    .onSubmit { commit() }
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 4)
                .fill(focused ? DS.Palette.fill(1.6) : .clear))
            .overlay(
                RoundedRectangle(cornerRadius: 4)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [2.5, 2.5]))
                    .foregroundStyle(focused
                                     ? DS.Palette.accent.opacity(0.6)
                                     : DS.Palette.tertiary.opacity(0.45))
            )
            if let rate = task.measuredRate {
                Text(String(format: "实测 %.1f/s", rate))
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(task.measuredRate.map { TaskRow.rateMatches(task, $0) } == true
                                     ? DS.Palette.tertiary : .orange)
                    .help("最近 10 轮的中位实测频率")
            }
        }
        .help("固定周期：每 \(Self.label(task.interval)) 发起一次查询。"
              + "查询本身更慢时会自动贴住，不会累积延迟。")
        .onAppear { text = Self.label(task.interval) }
        .onChange(of: task.interval) { v in
            if !focused { text = Self.label(v) }
        }
    }

    static func label(_ s: TimeInterval) -> String {
        IntervalFormat.label(s)
    }

    static func parse(_ raw: String) -> TimeInterval? {
        IntervalFormat.parse(raw)
    }

    private func commit() {
        guard let v = Self.parse(text) else {
            text = Self.label(task.interval); return
        }
        apply(min(max(v, GrabTask.minInterval), GrabTask.maxInterval))
    }

    private func apply(_ v: TimeInterval) {
        var n = task
        n.interval = v
        app.engine.update(n)
        text = Self.label(v)

        // 用户选了比全局节流更快的值：说明他明确要高速轮询，
        // 直接放开节流。否则界面上写着 20ms、实际跑 250ms，
        // 用户只会觉得「勾了没用」。
        if v < app.http.minInterval - 0.0001, !app.fastPolling {
            app.fastPolling = true
            app.showToast("已自动开启高速轮询以匹配 \(Self.label(v)) 间隔")
            app.engine.log(.info, "间隔设为 \(Self.label(v))，自动开启高速轮询")
        }
    }
}

// MARK: - 定时开抢

/// 定时开抢控件。
///
/// 对应原版「通用设置 → 定时抢票 [10:44:58]」：
///   · 可设定精确到秒的启动时刻
///   · 可设「提前多少秒进入轮询」——用轮询窗口覆盖放票瞬间
///   · 倒计时实时显示在任务行
struct ScheduleControl: View {
    @EnvironmentObject var app: AppState
    let task: GrabTask

    @State private var enabled = false
    @State private var timeText = ""
    @State private var leadText = "0"
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: DS.Space.s) {
            Toggle("定时开抢", isOn: Binding(
                get: { enabled },
                set: { on in
                    enabled = on
                    if on && timeText.isEmpty {
                        timeText = Self.defaultTime()
                    }
                    apply()
                }
            ))
            .toggleStyle(.checkbox)
            .font(DS.Font.caption)

            if enabled {
                TextField("HH:mm:ss", text: $timeText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11, design: .monospaced))
                    .multilineTextAlignment(.center)
                    .frame(width: 76, height: 22)
                    .background(RoundedRectangle(cornerRadius: 4)
                        .fill(DS.Palette.fill()))
                    .focused($focused)
                    .onSubmit { apply() }

                Text("提前")
                    .font(.system(size: 9))
                    .foregroundStyle(DS.Palette.tertiary)
                TextField("0", text: $leadText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11, design: .monospaced))
                    .multilineTextAlignment(.center)
                    .frame(width: 34, height: 22)
                    .background(RoundedRectangle(cornerRadius: 4)
                        .fill(DS.Palette.fill()))
                    .onSubmit { apply() }
                Text("秒")
                    .font(.system(size: 9))
                    .foregroundStyle(DS.Palette.tertiary)

                Button("应用") { apply() }
                    .buttonStyle(.plain)
                    .font(.system(size: 10))
                    .foregroundStyle(DS.Palette.accent)

                // 一键填入出发站起售时刻（12306 按出发站放票）
                if let st = taskSaleTime {
                    Button("起售 \(st.hhmm)") { fillSaleTime(st) }
                        .buttonStyle(.plain)
                        .font(.system(size: 10))
                        .foregroundStyle(Color.orange)
                        .help("\(task.condition.fromStation?.name ?? "") 每天 \(st.hhmmss) 放票")
                }
            }

            // 倒计时（倒到实际进入轮询的时刻 = 起售 − 提前量）
            if let start = task.scheduledStart, enabled {
                let remain = start.addingTimeInterval(-task.leadSeconds)
                                  .addingTimeInterval(-TimeSync.shared.offset)
                                  .timeIntervalSinceNow
                Text(remain > 0 ? ScheduleTimer.countdown(remain) : "已触发")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(remain > 0 ? DS.Palette.accent : .green)
            }

            Spacer()
        }
        .onAppear {
            enabled = task.scheduledStart != nil
            if let s = task.scheduledStart {
                let f = DateFormatter()
                f.dateFormat = "HH:mm:ss"
                f.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
                timeText = f.string(from: s)
                leadText = String(format: "%.0f", task.leadSeconds)
            }
        }
    }

    /// 默认给一个 60 秒后的时刻，避免用户被空值卡住
    private static func defaultTime() -> String {
        let d = Date().addingTimeInterval(60)
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        f.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        return f.string(from: d)
    }

    /// 任务出发站的起售时间
    private var taskSaleTime: SaleTime? {
        guard let f = task.condition.fromStation else { return nil }
        return app.saleTimes.saleTime(telecode: f.telecode)
    }

    /// 把起售时刻填入定时抢票。
    /// 定时抢票的语义是「到点才发请求」，而 12306 在起售时刻那一秒放票，
    /// 所以起售时刻正好是要填的值。
    private func fillSaleTime(_ st: SaleTime) {
        enabled = true
        // 定时框里填**起售时刻**（用户看到的是放票点），
        // 实际提前 30s 进入轮询，用连续请求覆盖放票瞬间的抖动。
        timeText = st.hhmmss
        leadText = "30"
        apply()
    }

    private func apply() {
        var n = task
        if enabled {
            guard let d = ScheduleTimer.date(fromHHMMSS: timeText) else {
                app.showToast("时间格式应为 HH:mm:ss")
                return
            }
            n.scheduledStart = d
            n.leadSeconds = max(0, Double(leadText) ?? 0)
        } else {
            n.scheduledStart = nil
            n.leadSeconds = 0
        }
        app.engine.update(n)

        if enabled, let d = n.scheduledStart {
            let remain = d.addingTimeInterval(n.leadSeconds)
                            .addingTimeInterval(-TimeSync.shared.offset)
                            .timeIntervalSinceNow
            app.showToast(remain > 0
                          ? "已设定 \(timeText) 开抢，倒计时 \(ScheduleTimer.countdown(remain))"
                          : "该时刻已过，将立即开抢")
        }
    }
}
