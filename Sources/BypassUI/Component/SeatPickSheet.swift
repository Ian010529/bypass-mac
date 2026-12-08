import SwiftUI
import BypassDomain

/// 席别选择弹层（悬浮卡片 + 遮罩）。
///
/// 为什么不用 `.popover`：
///   popover 需要锚定在某个视图上，而选择入口在 `ForEach` 的行内。
///   列表行带有 `.onHover` 状态，鼠标一移动就会触发整表重绘，
///   锚点视图被重建 → **popover 立即消失**（用户实测「鼠标移过去就没了」）。
///   同时 SwiftUI 在 ScrollView 内计算 popover 锚点经常偏移，
///   表现为「弹出的位置不对」。
///
/// 改为挂在 ResultsPane 顶层的 overlay：不依赖任何行视图，
/// 位置由代码固定，鼠标怎么动都不会消失，只有点遮罩或按钮才关闭。
struct SeatPickSheet: View {
    @EnvironmentObject var app: AppState

    let train: TrainResult
    let onConfirm: ([SeatType]) -> Void
    let onCancel: () -> Void

    @State private var picked: Set<SeatType> = []
    @State private var ready = false

    /// 该车次可参与建任务的席别：有票的可抢，无票但可候补的也能勾
    private var options: [SeatAvailability] {
        train.seats
            .filter { $0.type.isSeatLike }
            .filter {
                $0.isAvailable
                || $0.canWaitlist(trainCanBuy: train.canWebBuy == "Y")
            }
    }

    private var paxCount: Int {
        max(1, app.passengers.filter(\.isSelected).count)
    }

    var body: some View {
        ZStack {
            // 遮罩：点击关闭。不拦截滚动事件以外的东西。
            Color.black.opacity(DS.isDark ? 0.42 : 0.18)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { onCancel() }

            card
        }
        .transition(.opacity)
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Hairline()

            if options.isEmpty {
                emptyHint
            } else {
                VStack(spacing: 0) {
                    ForEach(options, id: \.type) { s in
                        row(s)
                        if s.type != options.last?.type {
                            Hairline().padding(.horizontal, DS.Space.l)
                        }
                    }
                }
            }

            Hairline()
            footer
        }
        .frame(width: 320)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.l, style: .continuous)
                .fill(DS.Palette.canvas)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.l, style: .continuous)
                .strokeBorder(DS.Palette.hairline, lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.18), radius: 24, y: 8)
        .onAppear {
            guard !ready else { return }
            ready = true
            if let first = options.first(where: { $0.isAvailable })?.type
                ?? options.first?.type {
                picked = [first]
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("\(train.trainCode)  \(train.fromStation)→\(train.toStation)")
                .font(DS.Font.bodyStrong)
                .lineLimit(1)
            HStack(spacing: DS.Space.s) {
                Text("\(train.startTime) — \(train.arriveTime)")
                    .font(.system(size: 10, design: .monospaced))
                Text("·")
                Text("\(paxCount) 人")
                    .font(.system(size: 10))
            }
            .foregroundStyle(DS.Palette.tertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, DS.Space.l)
        .padding(.vertical, DS.Space.m)
    }

    private var emptyHint: some View {
        Text(train.canWebBuy == "Y"
             ? "这趟车暂时没有可购或可候补的席别"
             : "这趟车暂不可预订（\(train.canWebBuy)）")
            .font(DS.Font.caption)
            .foregroundStyle(.orange)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(DS.Space.l)
    }

    private var footer: some View {
        HStack(spacing: DS.Space.s) {
            Button("全选") { picked = Set(options.map(\.type)) }
                .buttonStyle(.plain)
                .font(.system(size: 10))
                .foregroundStyle(DS.Palette.tertiary)

            Spacer(minLength: 0)

            Button("取消", action: onCancel)
                .buttonStyle(QuietButtonStyle())

            Button {
                onConfirm(ordered(picked))
            } label: {
                Text("建任务")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, DS.Space.l)
                    .frame(height: 26)
                    .background(RoundedRectangle(cornerRadius: DS.Radius.s)
                        .fill(DS.Palette.accent))
            }
            .buttonStyle(.plain)
            .disabled(picked.isEmpty)
            .opacity(picked.isEmpty ? 0.4 : 1)
        }
        .padding(.horizontal, DS.Space.l)
        .padding(.vertical, DS.Space.m)
    }

    /// 勾选席别全部无票/余票不足时的提示
    private var shortHint: String? {
        guard !picked.isEmpty else { return nil }
        let ok = train.seats.contains { s in
            picked.contains(s.type) && s.isAvailable
            && (s.count ?? Int.max) >= paxCount
        }
        if ok { return nil }
        // 区分「无票」和「票不够」
        let anyTicket = train.seats.contains {
            picked.contains($0.type) && $0.isAvailable
        }
        return anyTicket
            ? "余票不足 \(paxCount) 张，将转入候补"
            : "勾选的席别当前无票，将自动转入候补"
    }

    private func ordered(_ set: Set<SeatType>) -> [SeatType] {
        options.map(\.type).filter { set.contains($0) }
    }

    private func row(_ s: SeatAvailability) -> some View {
        let on = picked.contains(s.type)
        let canWait = s.canWaitlist(trainCanBuy: train.canWebBuy == "Y")
        let enough = (s.count ?? Int.max) >= paxCount
        return Button {
            if on { picked.remove(s.type) } else { picked.insert(s.type) }
        } label: {
            HStack(spacing: DS.Space.s) {
                Image(systemName: on ? "checkmark.square.fill" : "square")
                    .font(.system(size: 12))
                    .foregroundStyle(on ? DS.Palette.accent : DS.Palette.tertiary)
                    .frame(width: 15)

                Text(s.type.displayName)
                    .font(DS.Font.body)
                    .lineLimit(1)

                if s.isAvailable && !enough {
                    Text("票不足")
                        .font(.system(size: 8, weight: .medium))
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 3)
                        .padding(.vertical, 1)
                        .background(RoundedRectangle(cornerRadius: 3)
                            .fill(Color.orange.opacity(0.12)))
                        .fixedSize()
                } else if !s.isAvailable && canWait {
                    Text("候补")
                        .font(.system(size: 8, weight: .medium))
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 3)
                        .padding(.vertical, 1)
                        .background(RoundedRectangle(cornerRadius: 3)
                            .fill(Color.orange.opacity(0.12)))
                        .fixedSize()
                }

                Spacer(minLength: DS.Space.s)

                Text(s.text.isEmpty ? "—" : s.text)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(s.isAvailable && enough
                                     ? DS.Palette.secondary
                                     : Color.orange)
                    .lineLimit(1)
                    .fixedSize()
            }
            .padding(.horizontal, DS.Space.l)
            .padding(.vertical, DS.Space.m)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
