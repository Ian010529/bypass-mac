import Foundation

/// 下单进度。
///
/// 为什么需要它：一次成功下单在 12306 侧要 6 个步骤 + 排队等待，
/// 实测「命中 → 出票」用了 11 秒，其中 10 秒都在服务端排队。
/// 这 10 秒里如果界面不给任何反馈，用户会觉得程序卡死了——
/// 这也是「体感过了很久才弹出通知」的真正原因。
///
/// 每一步都带可展示的中文描述，界面直接把 `text` 显示在任务行上。
public enum OrderProgress: Equatable, Sendable {
    /// 让服务端接受订单请求
    case submitting
    /// 准备下单页（拿 leftTicketStr / key_check_isChange）
    case preparing
    /// 校验乘客信息
    case verifying
    /// 已拿到排队号
    case queued(position: Int, ticket: String)
    /// 占座中（confirmSingleForQueue）
    case reserving
    /// 服务端排队中：第几个、前面还有多少
    case waiting(position: Int, ahead: Int, seconds: Int)
    /// 确认出票（resultOrderForDcQueue）
    case confirming

    /// 直接显示在界面上的文字
    public var text: String {
        switch self {
        case .submitting:
            return "正在提交订单…"
        case .preparing:
            return "准备下单页…"
        case .verifying:
            return "校验乘客…"
        case .queued(let pos, let ticket):
            // 抓包 #714 实测：服务端常在排队早期返回 count=0，
            // 那是「尚未分配座位号」而不是真的第 0 位。
            let t = (ticket.isEmpty || ticket == "?") ? "" : "，余票 \(ticket)"
            if pos > 0 {
                return "已排队第 \(pos) 位\(t)"
            }
            return "已进入排队\(t)"
        case .reserving:
            return "正在占座…"
        case .waiting(let pos, let ahead, let sec):
            if ahead > 0 {
                if pos > 0 {
                    return "排队中 第 \(pos) 位，前面 \(ahead) 人"
                }
                return "排队中 前面 \(ahead) 人"
            }
            if pos > 0 {
                return "排队中 第 \(pos) 位，\(sec) 秒后再查"
            }
            return "排队中，\(sec) 秒后再查"
        case .confirming:
            return "正在确认出票…"
        }
    }

    /// 是否属于「等待类」进度（界面可以用不同的视觉强调）
    public var isWaiting: Bool {
        if case .waiting = self { return true }
        return false
    }
}
