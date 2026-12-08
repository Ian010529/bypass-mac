import SwiftUI
import BypassService
import BypassNet
import BypassDomain

/// 车票查询。
///
/// 布局取向（Linear / Arc 式）：
///   · 顶部一条搜索区，字号大、留白足，不用密集小控件
///   · 筛选收进弹层（popover），主界面只显示「已设 N 项」提示
///   · 结果列表大行高、多留白，信息靠字号与明度分层
///   · 未登录不弹横幅打断，只在角落提示
struct QueryView: View {
    @EnvironmentObject var app: AppState
    @State private var showFilter = false

    var body: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                // zIndex 必须显式抬高：
                // SwiftUI 的后绘制兄弟会盖住先绘制的，
                // 车站候选是搜索区内的 overlay，若不抬高层级，
                // 下方的登录提示和「车次」标题会画在候选列表之上，
                // 看起来就像候选框「半透明」。
                searchArea(width: geo.size.width)
                    .zIndex(1)
                Hairline()
                ResultsPane()
                    .zIndex(0)
            }
        }
        .background(DS.Palette.canvas)
    }

    // MARK: 搜索区

    private func searchArea(width w: CGFloat) -> some View {
        // 三个断点：
        //   ≥ 1000  单行：出发 ⇄ 到达 | 日期 | 票种 | 筛选 查询
        //   760-1000 单行但压缩站名与票种
        //   < 760   两行：上行站名+日期，下行票种+按钮
        let wide = w >= 1000
        let tiny = w < 760

        return VStack(spacing: DS.Space.m) {
            if tiny {
                HStack(alignment: .top, spacing: DS.Space.m) {
                    // 同上：候选 overlay 需要压过第二行
                    stationBlock(title: "From", zh: "出发", text: $app.fromText,
                                 candidates: app.fromCandidates,
                                 onChange: { app.searchFrom($0) },
                                 onPick: { app.pickFrom($0) },
                                 width: 110)
                    swapButton
                    stationBlock(title: "To", zh: "到达", text: $app.toText,
                                 candidates: app.toCandidates,
                                 onChange: { app.searchTo($0) },
                                 onPick: { app.pickTo($0) },
                                 width: 110)
                    Spacer(minLength: DS.Space.s)
                    dateBlock
                }
                HStack(spacing: DS.Space.m) {
                    ticketBlock
                    Spacer(minLength: DS.Space.s)
                    filterButton
                    searchButton
                }
                // 两行布局下给下拉留出空间，避免压住第二行
                .padding(.top, DS.Space.xs)
            } else {
                HStack(alignment: .center, spacing: wide ? DS.Space.l : DS.Space.m) {
                    // 见 body 注释：候选 overlay 需要压过下方所有兄弟视图
                    stationBlock(title: "From", zh: "出发", text: $app.fromText,
                                 candidates: app.fromCandidates,
                                 onChange: { app.searchFrom($0) },
                                 onPick: { app.pickFrom($0) },
                                 width: wide ? 148 : 120)
                    swapButton
                    stationBlock(title: "To", zh: "到达", text: $app.toText,
                                 candidates: app.toCandidates,
                                 onChange: { app.searchTo($0) },
                                 onPick: { app.pickTo($0) },
                                 width: wide ? 148 : 120)

                    if wide { VHairline(height: 34).padding(.horizontal, DS.Space.xs) }
                    dateBlock
                    if wide { VHairline(height: 34).padding(.horizontal, DS.Space.xs) }
                    ticketBlock

                    Spacer(minLength: DS.Space.s)
                    filterButton
                    searchButton
                }
                .zIndex(1)
            }

        }
        .padding(.horizontal, tiny ? DS.Space.l : DS.Space.xl)
        .padding(.top, DS.Space.l)
        .padding(.bottom, DS.Space.m)
    }

    // 车站：大字号，无边框，下方细线
    private func stationBlock(title: String, zh: String, text: Binding<String>,
                              candidates: [Station],
                              onChange: @escaping (String) -> Void,
                              onPick: @escaping (Station) -> Void,
                              width: CGFloat) -> some View {
        StationField(title: title, hint: zh, text: text,
                     candidates: candidates, onChange: onChange, onPick: onPick)
            .frame(width: width)
    }

    private var swapButton: some View {
        Button {
            withAnimation(DS.Motion.standard) { app.swapStations() }
        } label: {
            Image(systemName: "arrow.left.arrow.right")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(DS.Palette.tertiary)
                .frame(width: 22, height: 22)
                .background(Circle().fill(DS.Palette.card.opacity(0.5)))
        }
        .buttonStyle(.plain)
        .help("交换出发与到达")
    }

    private var dateBlock: some View {
        DateField(date: $app.condition.date,
                  saleTime: app.saleTimeForQuery(),
                  stationName: app.condition.fromStation?.name ?? "")
    }

    private var ticketBlock: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            QuietLabel(text: "TICKET  票种")
            Picker("", selection: $app.condition.purposeCode) {
                Text("成人").tag("ADULT")
                Text("学生").tag("0X00")
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 104)
        }
        .fixedSize()
    }

    private var filterButton: some View {
        Button {
            showFilter.toggle()
        } label: {
            HStack(spacing: DS.Space.xs) {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 11))
                Text("筛选")
                    .font(DS.Font.caption)
                if activeFilterCount > 0 {
                    Text("\(activeFilterCount)")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(DS.Palette.accent))
                }
            }
            .padding(.horizontal, DS.Space.m)
            .frame(height: 30)
            .background(RoundedRectangle(cornerRadius: DS.Radius.s)
                .fill(activeFilterCount > 0
                      ? DS.Palette.accent.opacity(0.12)
                      : DS.Palette.card.opacity(0.5)))
            .foregroundStyle(activeFilterCount > 0 ? DS.Palette.accent : DS.Palette.secondary)
        }
        .buttonStyle(.plain)
        .popover(isPresented: $showFilter, arrowEdge: .bottom) {
            FilterPopover().environmentObject(app)
        }
        .help("筛选车次与席别")
    }

    private var searchButton: some View {
        Button {
            Task { await app.query() }
        } label: {
            HStack(spacing: DS.Space.xs) {
                if app.querying {
                    ProgressView().controlSize(.small).scaleEffect(0.65)
                } else {
                    Image(systemName: "magnifyingglass").font(.system(size: 11))
                }
                Text(app.querying ? "查询中" : "查询")
            }
            .font(DS.Font.bodyStrong)
            .padding(.horizontal, DS.Space.l)
            .frame(height: 30)
            .background(RoundedRectangle(cornerRadius: DS.Radius.s)
                .fill(app.condition.isValid
                      ? DS.Palette.accent
                      : DS.Palette.fill()))
            .foregroundStyle(app.condition.isValid
                             ? Color.white
                             : DS.Palette.secondary)
        }
        .buttonStyle(.plain)
        .disabled(app.querying || !app.condition.isValid)
        .keyboardShortcut(.return, modifiers: [])
    }

    private var activeFilterCount: Int {
        var n = 0
        if !app.condition.seatFilter.isEmpty { n += 1 }
        if !app.condition.trainPrefixes.isEmpty { n += 1 }
        if !app.condition.departAfter.isEmpty || !app.condition.departBefore.isEmpty { n += 1 }
        return n
    }
}

// MARK: - 车站输入

struct StationField: View {
    let title: String
    let hint: String
    @Binding var text: String
    let candidates: [Station]
    let onChange: (String) -> Void
    let onPick: (Station) -> Void

    @FocusState private var focused: Bool
    @State private var hovering = false
    /// 用户从候选里点选过的站名
    @State private var selected: String? = nil

    /// 是否显示候选。全部由**当前状态直接算出**，不经过 @State 同步，
    /// 避免「点出去再点回来不弹」这类状态不同步问题。
    ///
    ///   · 必须有候选且文本非空
    ///   · 必须处于聚焦状态（失焦自动收起，无需额外处理）
    ///   · 文本不能是刚从这个列表点选过的站名
    private var shouldShowCandidates: Bool {
        guard focused, !candidates.isEmpty, !text.isEmpty else { return false }
        if let sel = selected, sel == text { return false }
        return true
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            HStack(spacing: 5) {
                Text(title)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(DS.Palette.tertiary)
                    .textCase(.uppercase)
                Text(hint)
                    .font(.system(size: 9))
                    .foregroundStyle(DS.Palette.tertiary.opacity(0.7))
            }

            TextField(hint, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 16, weight: .medium))
                .focused($focused)
                .onChange(of: text) { v in
                    // 用户改了文本 → 之前的点选结果失效，重新允许弹候选
                    if selected != nil, selected != v { selected = nil }
                    onChange(v)
                }
                .padding(.bottom, 4)
                .overlay(alignment: .bottom) {
                    Rectangle()
                        .fill(focused ? DS.Palette.accent : DS.Palette.hairline)
                        .frame(height: focused ? 1.5 : 1)
                }
        }
        .overlay(alignment: .topLeading) {
            if shouldShowCandidates {
                candidateList
                    .offset(y: 46)
            }
        }
        .zIndex(50)


    }

    private var candidateList: some View {
        // overlay 里不能用 ScrollView：布局阶段拿不到确定高度，内容会塌成 0。
        // 这里直接列 10 条，不做滚动。
        let shown = Array(candidates.prefix(10))
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(shown) { st in
                Button {
                    selected = st.name
                    focused = false
                    onPick(st)
                } label: {
                    HStack(spacing: DS.Space.s) {
                        Text(st.name)
                            .font(DS.Font.body)
                            .foregroundStyle(DS.Palette.primary)
                        if StationPriority.isHub(st.name) {
                            Image(systemName: "star.fill")
                                .font(.system(size: 6))
                                .foregroundStyle(DS.Palette.accent.opacity(0.7))
                        }
                        Spacer(minLength: DS.Space.m)
                        Text(st.telecode)
                            .font(.system(size: 9, design: .monospaced))
                            .foregroundStyle(DS.Palette.tertiary)
                    }
                    .padding(.horizontal, DS.Space.m)
                    .frame(height: 28)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            if candidates.count > shown.count {
                Hairline()
                Text("共 \(candidates.count) 个匹配，继续输入可缩小")
                    .font(.system(size: 9))
                    .foregroundStyle(DS.Palette.tertiary)
                    .padding(.horizontal, DS.Space.m)
                    .frame(height: 22)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.vertical, 4)
        .frame(width: 216)
        // 先铺一层实色底（不参与混合），再画圆角与投影。
        // 只用一个 .background(RoundedRectangle.fill) 时，
        // SwiftUI 会把整层按半透明合成，导致下层正文透上来。
        .background(DS.Palette.popover)
        .clipShape(RoundedRectangle(cornerRadius: DS.Radius.m))
        .overlay(RoundedRectangle(cornerRadius: DS.Radius.m)
            .strokeBorder(DS.Palette.popoverBorder))
        .compositingGroup()
        .shadow(color: .black.opacity(0.20), radius: 16, y: 6)
    }
}

// MARK: - 日期

struct DateField: View {
    @Binding var date: Date
    /// 出发站起售时间（可选，未加载时不显示）
    var saleTime: SaleTime? = nil
    /// 出发站名，用于 tooltip
    var stationName: String = ""
    @State private var show = false

    private static let fmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MMM d"
        f.locale = Locale(identifier: "en_US")
        return f
    }()
    private static let fmtFull: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
    private static let weekday: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "EEE"
        f.locale = Locale(identifier: "zh_CN")
        return f
    }()

    private var range: ClosedRange<Date> {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        return today...(cal.date(byAdding: .day, value: 14, to: today) ?? today)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            QuietLabel(text: "DATE  乘车日")
            Button { show.toggle() } label: {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(Self.fmt.string(from: date))
                        .font(.system(size: 16, weight: .medium, design: .default))
                    Text(Self.weekday.string(from: date))
                        .font(DS.Font.caption)
                        .foregroundStyle(DS.Palette.tertiary)
                }
                .padding(.bottom, 4)
                .frame(width: 96, alignment: .leading)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(DS.Palette.hairline).frame(height: 1)
                }
            }
            .buttonStyle(.plain)

            // 起售时间：12306 按**出发站**放票，买到票的时刻取决于它。
            // 原版在定时抢票里能看到这个时刻，这里常驻显示，省得用户自己查。
            if let st = saleTime {
                let passed = st.hasPassedToday()
                HStack(spacing: 3) {
                    Image(systemName: "clock")
                        .font(.system(size: 8))
                    Text("起售 \(st.hhmm)")
                        .font(.system(size: 9, design: .monospaced))
                    if passed {
                        Text("今日已开售")
                            .font(.system(size: 8))
                            .foregroundStyle(DS.Palette.tertiary)
                    }
                }
                .foregroundStyle(passed ? DS.Palette.tertiary : Color.orange)
                .help("\(stationName) 每天 \(st.hhmmss) 放票\n"
                      + "定时抢票可一键填入这个时刻")
            }
        }
        .popover(isPresented: $show, arrowEdge: .bottom) {
            VStack(spacing: 0) {
                DatePicker("", selection: $date, in: range, displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .labelsHidden()
                    .padding(DS.Space.m)
                Hairline()
                HStack(spacing: DS.Space.s) {
                    Button("今天") { date = Date(); show = false }
                        .buttonStyle(QuietButtonStyle())
                    Button("明天") {
                        date = Calendar.current.date(byAdding: .day, value: 1, to: Date()) ?? Date()
                        show = false
                    }
                    .buttonStyle(QuietButtonStyle())
                    Spacer()
                }
                .padding(DS.Space.m)
            }
            .frame(width: 270)
        }
    }
}

// MARK: - 筛选弹层

struct FilterPopover: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss

    private let seats: [SeatType] = [.ze, .zy, .swz, .yz, .rw, .yw, .gr, .wz, .tz]
    private let prefixes = ["G", "D", "C", "Z", "T", "K", "L", "Y"]

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.l) {
            // 站点范围。12306 按城市查询，默认含同城站，
            // 否则「北京→上海」只会剩 5 趟（46 趟北京南全被滤掉）。
            group("范围") {
                chip("含同城其它站", on: Binding(
                    get: { app.condition.includeSameCityStations },
                    set: { app.condition.includeSameCityStations = $0 }))
            }

            group("席别") {
                FlowLayout(spacing: DS.Space.xs) {
                    ForEach(seats, id: \.self) { s in
                        chip(s.displayName, on: Binding(
                            get: { app.condition.seatFilter.contains(s) },
                            set: { v in
                                if v { app.condition.seatFilter.insert(s) }
                                else { app.condition.seatFilter.remove(s) }
                            }))
                    }
                }
            }

            group("车次类型") {
                FlowLayout(spacing: DS.Space.xs) {
                    ForEach(prefixes, id: \.self) { p in
                        chip(p, on: Binding(
                            get: { app.condition.trainPrefixes.contains(p) },
                            set: { v in
                                if v { app.condition.trainPrefixes.insert(p) }
                                else { app.condition.trainPrefixes.remove(p) }
                            }))
                    }
                }
            }

            group("出发时段") {
                HStack(spacing: DS.Space.s) {
                    SoftField(placeholder: "00:00", text: $app.condition.departAfter,
                              width: 66, mono: true, align: .center)
                    Text("—").font(DS.Font.caption).foregroundStyle(DS.Palette.tertiary)
                    SoftField(placeholder: "23:59", text: $app.condition.departBefore,
                              width: 66, mono: true, align: .center)
                    Spacer()
                }
            }

            Toggle("仅显示可网购车次", isOn: $app.condition.onlyCanBuy)
                .toggleStyle(.checkbox)
                .font(DS.Font.body)

            Hairline()

            HStack {
                Button("重置") {
                    app.condition.seatFilter = []
                    app.condition.trainPrefixes = []
                    app.condition.departAfter = ""
                    app.condition.departBefore = ""
                }
                .buttonStyle(QuietButtonStyle())

                Spacer()

                Button("完成") { dismiss() }
                    .buttonStyle(QuietButtonStyle(prominent: true))
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(DS.Space.l)
        .frame(width: 300)
    }

    private func group<C: View>(_ title: String, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            QuietLabel(text: title)
            content()
        }
    }

    private func chip(_ label: String, on: Binding<Bool>) -> some View {
        Button { on.wrappedValue.toggle() } label: {
            Text(label)
                .font(DS.Font.caption)
                .padding(.horizontal, DS.Space.s)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: DS.Radius.s)
                        .fill(on.wrappedValue
                              ? DS.Palette.accent.opacity(0.14)
                              : DS.Palette.card.opacity(0.6)))
                .foregroundStyle(on.wrappedValue ? DS.Palette.accent : DS.Palette.secondary)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 工具

struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? 280
        var x: CGFloat = 0, y: CGFloat = 0, lineH: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x + s.width > maxW && x > 0 { x = 0; y += lineH + spacing; lineH = 0 }
            x += s.width + spacing
            lineH = max(lineH, s.height)
        }
        return CGSize(width: maxW, height: y + lineH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize,
                       subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, lineH: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x + s.width > bounds.maxX && x > bounds.minX {
                x = bounds.minX; y += lineH + spacing; lineH = 0
            }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing
            lineH = max(lineH, s.height)
        }
    }
}
