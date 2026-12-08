import SwiftUI
import BypassDomain

/// 任务席别编辑弹层（遮罩 + 悬浮卡片）。
///
/// 与 `SeatPickSheet` 同样用 overlay 而非 popover：
/// 任务行的 `lastMessage` 每轮轮询都在变，行视图持续重绘，
/// popover 的锚点会被反复销毁，表现为「刚点开就消失」。
struct SeatEditorSheet: View {
    @EnvironmentObject var app: AppState

    let task: GrabTask
    let onClose: () -> Void

    @State private var picked: Set<SeatType> = []
    @State private var ready = false

    /// 该车次当前可选的席别。
    /// 优先用最近一次查询结果；查不到（如任务来自历史记录）时给全部席别。
    private var options: [SeatType] {
        let codes = Set(task.trains)
        let match = app.results.filter {
            codes.isEmpty || codes.contains($0.trainCode)
        }
        var seen = Set<SeatType>()
        var out: [SeatType] = []
        for tr in match {
            for s in tr.seats where s.type.isSeatLike {
                if seen.insert(s.type).inserted { out.append(s.type) }
            }
        }
        return out.isEmpty ? SeatType.allSeatLike : out
    }

    private var paxCount: Int {
        max(1, task.passengers.count)
    }

    var body: some View {
        ZStack {
            Color.black.opacity(DS.isDark ? 0.42 : 0.18)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { onClose() }

            card
        }
        .transition(.opacity)
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Hairline()

            VStack(spacing: 0) {
                ForEach(options, id: \.self) { t in
                    row(t)
                    if t != options.last {
                        Hairline().padding(.horizontal, DS.Space.l)
                    }
                }
            }

            if picked.count > 1 {
                Text("按顺序尝试：" + ordered(picked).map(\.displayName).joined(separator: " → "))
                    .font(.system(size: 9))
                    .foregroundStyle(DS.Palette.tertiary)
                    .padding(.horizontal, DS.Space.l)
                    .padding(.vertical, DS.Space.s)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Hairline()
            footer
        }
        .frame(width: 300)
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
            picked = Set(task.seats)
            if picked.isEmpty { picked = Set(options.prefix(1)) }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("\(task.trains.first ?? "任意车次")  席别")
                .font(DS.Font.bodyStrong)
            Text("勾选要抢的席别（可多选）· \(paxCount) 人")
                .font(DS.Font.caption)
                .foregroundStyle(DS.Palette.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, DS.Space.l)
        .padding(.vertical, DS.Space.m)
    }

    private var footer: some View {
        HStack(spacing: DS.Space.s) {
            Button("全选") { picked = Set(options) }
                .buttonStyle(.plain)
                .font(.system(size: 10))
                .foregroundStyle(DS.Palette.tertiary)
            Spacer(minLength: 0)
            Button("取消", action: onClose)
                .buttonStyle(QuietButtonStyle())
            Button {
                commit()
            } label: {
                Text("保存")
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

    private func ordered(_ set: Set<SeatType>) -> [SeatType] {
        options.filter { set.contains($0) }
    }

    private func commit() {
        var n = task
        n.seats = ordered(picked)
        app.engine.update(n)
        app.persist()
        app.showToast("席别已更新为 \(n.seats.map(\.displayName).joined(separator: "/"))")
        onClose()
    }

    private func row(_ t: SeatType) -> some View {
        let on = picked.contains(t)
        return Button {
            if on { picked.remove(t) } else { picked.insert(t) }
        } label: {
            HStack(spacing: DS.Space.s) {
                Image(systemName: on ? "checkmark.square.fill" : "square")
                    .font(.system(size: 12))
                    .foregroundStyle(on ? DS.Palette.accent : DS.Palette.tertiary)
                    .frame(width: 15)
                Text(t.displayName).font(DS.Font.body)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, DS.Space.l)
            .padding(.vertical, DS.Space.m)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

extension SeatType {
    /// 全部「像座位」的席别（供兜底使用）
    static var allSeatLike: [SeatType] {
        [.swz, .tz, .zy, .ze, .gr, .rw, .yw, .rz, .wz]
    }
}
