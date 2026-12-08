import SwiftUI
import BypassService
import BypassNet
import BypassDomain

/// 出票成功：全屏遮罩式强提示。
/// 抢票工具最关键的一刻就是「抢到了」，必须让用户不可能错过。
struct SuccessOverlay: View {
    let info: AppState.SuccessInfo
    let onClose: () -> Void
    let onViewOrders: () -> Void

    @State private var appear = false

    var body: some View {
        ZStack {
            Color.black.opacity(appear ? 0.45 : 0)
                .ignoresSafeArea()
                .onTapGesture { onClose() }

            VStack(spacing: 18) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 56))
                    .foregroundStyle(.green)
                    .scaleEffect(appear ? 1 : 0.5)

                Text("抢票成功")
                    .font(.system(size: 26, weight: .bold, design: .rounded))

                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        Text(info.trainCode)
                            .font(.system(size: 20, weight: .semibold, design: .rounded))
                        Text(info.seat)
                            .font(.callout)
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(RoundedRectangle(cornerRadius: 5)
                                .fill(Color.accentColor.opacity(0.15)))
                    }
                    Text("\(info.from) → \(info.to)")
                        .font(.callout).foregroundStyle(.secondary)
                    if !info.date.isEmpty {
                        Text(info.date).font(.caption).foregroundStyle(.tertiary)
                    }
                }

                VStack(spacing: 3) {
                    Text("订单号").font(.caption2).foregroundStyle(.tertiary)
                    Text(info.orderId)
                        .font(.system(size: 17, weight: .bold, design: .monospaced))
                        .textSelection(.enabled)
                }
                .padding(.vertical, 9).padding(.horizontal, 16)
                .background(RoundedRectangle(cornerRadius: 8)
                    .fill(Color.green.opacity(0.12)))

                Text("请尽快到 12306 完成支付（约 30 分钟内）")
                    .font(.caption)
                    .foregroundStyle(.orange)

                HStack(spacing: 10) {
                    Button("关闭") { onClose() }
                        .controlSize(.large)
                        .keyboardShortcut(.cancelAction)

                    Button {
                        onViewOrders()
                    } label: {
                        Label("查看订单", systemImage: "ticket")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding(30)
            .frame(width: 400)
            .background(
                RoundedRectangle(cornerRadius: 16)
                    .fill(DS.Palette.popover)
                    .overlay(RoundedRectangle(cornerRadius: 16)
                        .strokeBorder(DS.Palette.popoverBorder))
                    .shadow(color: .black.opacity(0.28), radius: 30, y: 10)
            )
            .scaleEffect(appear ? 1 : 0.92)
            .opacity(appear ? 1 : 0)
        }
        .onAppear {
            withAnimation(DS.Motion.pop) {
                appear = true
            }
        }
    }
}

/// 顶部短暂提示条
struct ToastBar: View {
    let text: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle.fill")
                .foregroundStyle(.tint)
            Text(text).font(.callout)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(
            Capsule()
                .fill(DS.Palette.popover)
                .overlay(Capsule().strokeBorder(DS.Palette.popoverBorder))
                .shadow(color: .black.opacity(0.16), radius: 10, y: 3)
        )
        .padding(.top, 12)
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}
