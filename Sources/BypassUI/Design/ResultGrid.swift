import SwiftUI
import BypassService
import BypassNet
import BypassDomain

/// 车次列表的**统一列定义**。
///
/// 之前表头（listHeader）和数据行（row）各写一套布局：
/// 表头用 HStack(spacing:)，行内每一列用写死的 `.frame(width:)`，
/// 两边内边距还不一样（m/l/xl 混用）。结果是列对不齐、
/// 时间被压到换行（"12:3" / "8"）、行高忽高忽低。
///
/// 这里把列宽收敛成一份定义，表头和行都从它取值，保证同宽同序。
enum ResultGrid {

    /// 一列的身份
    enum Column: String, CaseIterable {
        case train      // 车次
        case times      // 发车 → 到达 + 历时
        case route      // 出发站 → 到达站
        case seats      // 席别徽标
        case action     // 操作

        var title: String {
            switch self {
            case .train:  return "车次"
            case .times:  return "时刻"
            case .route:  return "区间"
            case .seats:  return "余票"
            case .action: return ""
            }
        }
    }

    /// 断点：窗口越窄，隐藏越多的列
    struct Layout {
        var showRoute: Bool
        var showSeats: Bool
        var trainW: CGFloat
        var timesW: CGFloat
        var routeW: CGFloat
        var seatsW: CGFloat
        var actionW: CGFloat

        /// 每列之间的固定间距
        var gap: CGFloat
        /// 左右外边距
        var inset: CGFloat
    }

    static func layout(for width: CGFloat) -> Layout {
        // 三档：宽 ≥1080 全显示；760–1080 收起区间；<760 只留核心
        if width >= 1080 {
            return Layout(showRoute: true, showSeats: true,
                          trainW: 64, timesW: 208, routeW: 150,
                          seatsW: 210, actionW: 92,
                          gap: DS.Space.m, inset: DS.Space.xl)
        }
        if width >= 900 {
            return Layout(showRoute: true, showSeats: true,
                          trainW: 58, timesW: 186, routeW: 120,
                          seatsW: 168, actionW: 84,
                          gap: DS.Space.s, inset: DS.Space.l)
        }
        if width >= 760 {
            return Layout(showRoute: false, showSeats: true,
                          trainW: 52, timesW: 168, routeW: 0,
                          seatsW: 140, actionW: 76,
                          gap: DS.Space.s, inset: DS.Space.l)
        }
        return Layout(showRoute: false, showSeats: false,
                      trainW: 48, timesW: 152, routeW: 0,
                      seatsW: 0, actionW: 40,
                      gap: DS.Space.xs, inset: DS.Space.m)
    }

    /// 时刻区内部分配：左侧发车、中间箭头+历时、右侧到达
    static func timesSplit(_ layout: Layout) -> (start: CGFloat, mid: CGFloat, end: CGFloat) {
        let mid: CGFloat = 54
        let rest = max(0, layout.timesW - mid)
        let half = (rest / 2).rounded()
        return (half, mid, rest - half)
    }
}

/// 表头：与数据行共用 ResultGrid.layout，逐列同宽。
struct ResultGridHeader: View {
    let width: CGFloat
    let count: Int
    let querying: Bool
    let error: String?

    @Binding var sortKey: ResultsPane.SortKey
    @Binding var ascending: Bool

    var body: some View {
        let L = ResultGrid.layout(for: width)
        HStack(spacing: L.gap) {
            // 列1：车次 —— 放趟数，避免占掉「时刻」的排序位
            HStack(spacing: DS.Space.xs) {
                Text(count > 0 ? "\(count) 趟" : "车次")
                    .font(DS.Font.caption)
                    .foregroundStyle(count > 0 ? DS.Palette.secondary : DS.Palette.tertiary)
                    .lineLimit(1)
                if querying {
                    ProgressView().controlSize(.small).scaleEffect(0.55)
                }
            }
            .frame(width: L.trainW, alignment: .leading)

            // 列2：时刻 —— 承载「发车」排序
            sortButton("发车", .depart)
                .frame(width: L.timesW, alignment: .leading)

            // 列3：区间
            if L.showRoute {
                Text("区间")
                    .font(DS.Font.caption)
                    .foregroundStyle(DS.Palette.tertiary)
                    .frame(width: L.routeW, alignment: .leading)
            }

            Spacer(minLength: 0)

            // 列4：席别 —— 承载「价格」排序
            if L.showSeats {
                sortButton("价格", .price)
                    .frame(width: L.seatsW, alignment: .trailing)
            }

            // 列5：操作 —— 承载「历时」排序
            sortButton("历时", .duration)
                .frame(width: L.actionW, alignment: .trailing)
        }
        .padding(.horizontal, L.inset)
        .frame(height: 32)
        .overlay(alignment: .leading) {
            if let e = error {
                Text(e)
                    .font(DS.Font.caption)
                    .foregroundStyle(.orange)
                    .lineLimit(1)
                    .padding(.leading, L.inset + L.trainW + L.gap)
            }
        }
    }

    private func sortButton(_ title: String, _ key: ResultsPane.SortKey) -> some View {
        Button {
            if sortKey == key { ascending.toggle() } else { sortKey = key }
        } label: {
            HStack(spacing: 3) {
                Text(title).font(DS.Font.caption)
                if sortKey == key {
                    Image(systemName: ascending ? "chevron.up" : "chevron.down")
                        .font(.system(size: 7, weight: .bold))
                }
            }
            .foregroundStyle(sortKey == key ? DS.Palette.primary : DS.Palette.tertiary)
            .lineLimit(1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
