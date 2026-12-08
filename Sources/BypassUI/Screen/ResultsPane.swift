import SwiftUI
import BypassService
import BypassNet
import BypassDomain

/// 车次结果列表。
///
/// 视觉取向：大行高、多留白、无斑马纹、无竖线。
/// 每行靠「时刻字号大 + 站名小字 + 席别徽标」自然分层，
/// 不画格子，不用背景填充区分行。
struct ResultsPane: View {
    @EnvironmentObject var app: AppState
    /// 正在为哪个车次选席别（nil = 未打开）
    @State private var seatPickerFor: TrainResult?

    @State private var sortKey: SortKey = .depart
    @State private var ascending = true
    @State private var hoveredId: String?

    enum SortKey: String, CaseIterable {
        case depart = "出发时间"
        case duration = "历时"
        case price = "价格"
    }

    private var sorted: [TrainResult] {
        app.results.sorted { a, b in
            // 站点匹配优先：用户所选站直达的排在同城其它站之前。
            // 12306 按城市返回，汕尾→广州南 会带出陆丰→广州东 等 177 趟，
            // 不排序的话用户第一眼看到的多半不是自己要的车站。
            let sa = stationRank(a), sb = stationRank(b)
            if sa != sb { return sa < sb }
            let r: Bool
            switch sortKey {
            case .depart:   r = a.startTime < b.startTime
            case .duration: r = a.durationMinutes < b.durationMinutes
            case .price:    r = a.startTime < b.startTime
            }
            return ascending ? r : !r
        }
    }

    /// 0 = 出发与到达都与所选站完全一致
    /// 1 = 只有一端一致
    /// 2 = 两端都是同城其它站
    private func stationRank(_ t: TrainResult) -> Int {
        var miss = 0
        if let f = app.condition.fromStation, t.fromStation != f.name { miss += 1 }
        if let to = app.condition.toStation, t.toStation != to.name { miss += 1 }
        return miss
    }

    var body: some View {
        GeometryReader { geo in
            content(width: geo.size.width)
        }
    }

    private func content(width w: CGFloat) -> some View {
        VStack(spacing: 0) {
            ResultGridHeader(width: w,
                             count: app.results.count,
                             querying: app.querying,
                             error: app.lastQueryError,
                             sortKey: $sortKey,
                             ascending: $ascending)
            Hairline()
            if app.results.isEmpty {
                empty
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(sorted) { t in
                            row(t, width: w)
                            if t.id != sorted.last?.id {
                                Hairline()
                                    .padding(.horizontal, ResultGrid.layout(for: w).inset)
                            }
                        }
                    }
                    .padding(.bottom, DS.Space.xl)
                }
            }
        }
        // 席别选择挂在**顶层**，不挂在滚动列表的行内。
        //
        // 之前用 .popover 绑在每行的「+ 抢」按钮上，结果：
        //   · 行有 .onHover，鼠标一动就触发整表重绘
        //   · 重绘导致 popover 锚点视图被销毁 → 弹层立即消失
        //   · ScrollView 内计算锚点还会偏移 → 位置不对
        // 顶层 overlay 不依赖任何行视图，位置固定、鼠标怎么动都不消失。
        .overlay {
            if let tr = seatPickerFor {
                SeatPickSheet(train: tr) { picked in
                    seatPickerFor = nil
                    addTask(for: tr, seats: picked)
                } onCancel: {
                    seatPickerFor = nil
                }
            }
        }
        .animation(DS.Motion.quick, value: seatPickerFor?.id)
    }

    // MARK: 空状态

    private var empty: some View {
        EmptyState(
            icon: "tram",
            title: app.querying ? "正在查询…" : "还没有车次",
            hint: app.querying ? nil : "在上方选择出发与到达站，然后按回车查询"
        )
    }

    // MARK: 行

    private func row(_ t: TrainResult, width w: CGFloat) -> some View {
        let hover = hoveredId == t.id
        let grabbed = !t.orderId.isEmpty
        let L = ResultGrid.layout(for: w)
        let T = ResultGrid.timesSplit(L)

        return HStack(spacing: L.gap) {
            // ── 车次
            VStack(alignment: .leading, spacing: 1) {
                Text(t.trainCode)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(t.trainCode.hasPrefix("G")
                                     ? DS.Palette.accent : DS.Palette.primary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                if grabbed {
                    Text(t.orderId.isEmpty ? "已抢到" : t.orderId)
                        .font(.system(size: 8, design: .monospaced))
                        .foregroundStyle(.green)
                        .lineLimit(1)
                }
            }
            .frame(width: L.trainW, alignment: .leading)

            // ── 时刻：发车 | 箭头+历时 | 到达（三格固定宽，永不换行）
            HStack(spacing: 0) {
                Text(t.startTime)
                    .font(.system(size: 15, weight: .semibold, design: .monospaced))
                    .lineLimit(1)
                    .fixedSize()
                    .frame(width: T.start, alignment: .leading)

                VStack(spacing: 0) {
                    Image(systemName: "arrow.right")
                        .font(.system(size: 7, weight: .semibold))
                        .foregroundStyle(DS.Palette.tertiary)
                    Text(t.duration)
                        .font(.system(size: 8, design: .monospaced))
                        .foregroundStyle(DS.Palette.tertiary)
                        .lineLimit(1)
                        .fixedSize()
                }
                .frame(width: T.mid)

                Text(t.arriveTime)
                    .font(.system(size: 15, weight: .semibold, design: .monospaced))
                    .foregroundStyle(DS.Palette.secondary)
                    .lineLimit(1)
                    .fixedSize()
                    .frame(width: T.end, alignment: .trailing)
            }
            .frame(width: L.timesW, alignment: .leading)

            // ── 区间
            if L.showRoute {
                let offFrom = app.condition.fromStation.map { t.fromStation != $0.name } ?? false
                let offTo = app.condition.toStation.map { t.toStation != $0.name } ?? false
                let offCity = offFrom || offTo
                HStack(spacing: 2) {
                    Text("\(t.fromStation) → \(t.toStation)")
                        .font(DS.Font.caption)
                        .foregroundStyle(offCity ? Color.orange : DS.Palette.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if offCity {
                        Text("同城")
                            .font(.system(size: 8, weight: .medium))
                            .foregroundStyle(Color.orange)
                            .padding(.horizontal, 3)
                            .padding(.vertical, 1)
                            .background(RoundedRectangle(cornerRadius: 3)
                                .fill(Color.orange.opacity(0.12)))
                    }
                }
                .frame(width: L.routeW, alignment: .leading)
                .help(offCity
                      ? "这趟车不从「\(app.condition.fromStation?.name ?? "")」出发。"
                        + "点 + 建任务时会按这行的实际站点锁定"
                      : "")
            }

            Spacer(minLength: 0)

            // ── 席别
            if L.showSeats {
                HStack(spacing: DS.Space.xs) {
                    let shown = Self.pickSeats(t, max: w >= 1080 ? 3 : 2)
                    ForEach(shown, id: \.type) { s in seatBadge(s, canBuy: t.canWebBuy == "Y") }
                    let total = t.seats.filter { $0.type.isSeatLike && !$0.text.isEmpty }.count
                    if total > shown.count {
                        Text("+\(total - shown.count)")
                            .font(.system(size: 9))
                            .foregroundStyle(DS.Palette.tertiary)
                    }
                }
                .frame(width: L.seatsW, alignment: .trailing)
            }

            // ── 操作
            HStack(spacing: DS.Space.xs) {
                if grabbed {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.green)
                } else {
                    // 点开选席别。之前是「直接用第一个有票席别建任务」，
                    // 用户既看不到选了什么、也没法指定要二等座还是一等座，
                    // 抢到不符合预期的席别时只能事后取消。
                    Button { seatPickerFor = t } label: {
                        HStack(spacing: 2) {
                            Image(systemName: "plus").font(.system(size: 9, weight: .bold))
                            if w >= 900 {
                                Text(hover ? "建任务" : "抢")
                                    .font(.system(size: 10, weight: .medium))
                            }
                        }
                        .foregroundStyle(DS.Palette.accent)
                        .padding(.horizontal, DS.Space.xs)
                        .frame(height: 22)
                        .background(RoundedRectangle(cornerRadius: DS.Radius.s)
                            .fill(DS.Palette.accent.opacity(hover ? 0.14 : 0.07)))
                    }
                    .buttonStyle(.plain)
                    .help("用这趟车创建抢票任务")
                }
            }
            .frame(width: L.actionW, alignment: .trailing)
        }
        .padding(.horizontal, L.inset)
        .padding(.vertical, DS.Space.s)
        .frame(minHeight: 44)
        .background(hover && !grabbed
                    ? DS.Palette.hover
                    : (grabbed ? Color.green.opacity(DS.isDark ? 0.10 : 0.05) : .clear))
        .contentShape(Rectangle())
        .onHover { hovering in
            hoveredId = hovering ? t.id : (hoveredId == t.id ? nil : hoveredId)
        }
    }

    /// 挑出要展示的席别：优先有票的，其次按席别顺序补齐
    static func pickSeats(_ t: TrainResult, max n: Int) -> [SeatAvailability] {
        let canBuy = t.canWebBuy == "Y"
        let usable = t.seats.filter { $0.type.isSeatLike && !$0.text.isEmpty }
        // 顺序：有票 → 可候补 → 其余，保证用户第一眼看到能下手的那一档
        let avail = usable.filter { $0.isAvailable }
        let waitlist = usable.filter { $0.canWaitlist(trainCanBuy: canBuy) }
        var out: [SeatAvailability] = []
        for s in avail + waitlist + usable where !out.contains(where: { $0.type == s.type }) {
            out.append(s)
            if out.count >= n { break }
        }
        return out
    }

    private func seatBadge(_ s: SeatAvailability, canBuy: Bool = true) -> some View {
        let avail = s.isAvailable
        // 12306 不返回候补标记，这里按规则推导：
        // 无票 + 车次可预订 → 该席别可候补，显示「候补」而不是「无」
        let waitlist = s.canWaitlist(trainCanBuy: canBuy)
        let short = s.type.displayName
            .replacingOccurrences(of: "座", with: "")
            .replacingOccurrences(of: "(学)", with: "学")

        let valueText: String = avail ? s.text : (waitlist ? "候补" : "无")
        let valueColor: Color = avail
            ? DS.Palette.primary
            : (waitlist ? Color.orange : DS.Palette.tertiary)

        return HStack(spacing: 3) {
            Text(short)
                .font(.system(size: 9))
                .foregroundStyle(DS.Palette.tertiary)
                .lineLimit(1)
            Text(valueText)
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(valueColor)
                .lineLimit(1)
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 3)
        .fixedSize(horizontal: true, vertical: false)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.s)
                .fill(avail
                      ? DS.Palette.accent.opacity(0.07)
                      : (waitlist ? Color.orange.opacity(0.10)
                                  : DS.Palette.primary.opacity(0.03))))
    }

    /// 建任务。
    /// - Parameter seats: 用户在席别选择里勾选的席别（可多个）。
    ///   为空时退回旧的「自动挑第一个」行为，仅供内部兜底。
    private func addTask(for t: TrainResult, seats picked: [SeatType] = []) {
        let canBuy = t.canWebBuy == "Y"

        // 乘客先算出来：后面判余票是否够所有人
        var pax = app.passengers.filter(\.isSelected)
        if pax.isEmpty, let first = app.passengers.first {
            var chosen = first
            chosen.isSelected = true
            pax = [chosen]
            app.showToast("已自动选择乘客 " + first.name + "，可在左侧调整")
        }
        let paxCount = pax.count

        // 有票 → 正常抢；无票但可候补 → 建候补任务
        let seats = picked.filter { $0.isSeatLike }
        let waitlistOnly: Bool
        if !seats.isEmpty {
            // 勾选的席别如果全都「无票 或 余票不够所有人」，就走候补。
            //
            // 注意必须比人数：余票 3 张而勾了 5 人时，
            // isAvailable 仍为 true，但下单必失败。
            let anyEnough = t.seats.contains { s in
                seats.contains(s.type) && s.isAvailable
                && (s.count ?? Int.max) >= max(1, paxCount)
            }
            waitlistOnly = !anyEnough
        } else if t.availableSeats.contains(where: { $0.type.isSeatLike }) {
            waitlistOnly = false
        } else {
            waitlistOnly = true
        }
        let seatList = seats.isEmpty
            ? [t.availableSeats.first(where: { $0.type.isSeatLike })?.type
                ?? t.seats.first(where: { $0.type.isSeatLike })?.type ?? .ze]
            : seats
        if seatList.isEmpty {
            app.showToast(canBuy ? "这趟车没有可购/可候补席别"
                                 : "这趟车暂不可预订（\(t.canWebBuy)）")
            return
        }

        guard !pax.isEmpty else {
            app.showToast("账号下没有可用乘客，请先到 12306 添加乘车人")
            return
        }

        // 单订单乘客上限（12306 限制 5 人，超了服务端会拒且原因含糊）
        if pax.count > GrabTask.maxPassengersPerOrder {
            app.showToast("单订单最多 \(GrabTask.maxPassengersPerOrder) 人，"
                          + "当前选了 \(pax.count) 人，请拆分任务")
            return
        }

        var task = GrabTask(
            name: "\(t.trainCode) \(t.fromStation)→\(t.toStation)",
            condition: app.condition,
            trains: [t.trainCode],
            seats: seatList,
            passengers: pax,
            // 关键：把这一行的**实际**站点锁定进任务。
            // 用户选「北京」时这行可能是「北京南」发车，
            // 不锁定就会被引擎当成「站点不匹配」永远不命中。
            pinnedFrom: t.fromStation,
            pinnedTo: t.toStation
        )
        if waitlistOnly {
            // 无票：直接走候补，不再死等余票
            task.waitlistWhenSoldOut = true
        }
        app.engine.addTask(task)
        // 必须立刻落盘：addTask 只改内存里的 engine.tasks，
        // 不 persist 的话重启就丢——实测表现为「建了任务，
        // 重启后列表空了」。
        app.persist()
        app.selection = .tasks
        let names = seatList.map(\.displayName).joined(separator: "/")
        app.showToast(waitlistOnly
                      ? "已创建候补任务 \(t.trainCode) \(names)"
                      : "已创建任务 \(t.trainCode) \(names)")
    }
}
