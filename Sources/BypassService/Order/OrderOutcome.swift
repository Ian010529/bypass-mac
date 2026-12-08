import Foundation
import BypassNet
import BypassDomain

/// 下单失败的分类与应对策略。
///
/// 12306 的失败原因文案不稳定，但大体归为几类，处置方式差别很大：
///
///   soldOut     余票不足        → 换席别/换车次，别死磕
///   noSeat      该席别不可售    → 从候选里剔除该席别
///   queueFull   排队人数过多    → 稍等再试，别立即重试
///   dupOrder    已有未完成订单  → 必须人工处理，继续重试只会全部失败
///   verify      需要验证码/滑块 → 当前无法自动过，提示用户
///   session     登录失效        → 停止并要求重新登录
///   transient   网络抖动        → 直接重试
public enum OrderOutcome {
    case soldOut, noSeat, queueFull, dupOrder, verify, session, transient, unknown

    public static func classify(_ message: String) -> OrderOutcome {
        let m = message
        func has(_ words: [String]) -> Bool { words.contains { m.contains($0) } }

        if has(["登录", "会话", "重新登录", "noLogin"]) { return .session }
        if has(["未完成订单", "已有订单", "重复订单", "今日已购", "存在未完成"]) { return .dupOrder }
        if has(["验证码", "滑块", "验证失败", "randCode"]) { return .verify }
        if has(["余票不足", "票已售完", "无票", "已售完", "票不够"]) { return .soldOut }
        if has(["排队人数", "超出", "队列已满", "人数过多"]) { return .queueFull }
        if has(["不可售", "不办理", "该席别", "停售", "区间限售", "限售"]) { return .noSeat }
        if has(["超时", "timeout", "网络", "系统忙", "请稍后", "稍后再试"]) { return .transient }
        return .unknown
    }

    /// 建议的等待时间（秒）
    public var retryDelay: TimeInterval {
        switch self {
        case .soldOut:   return 1.0     // 继续盯，但不必急
        case .noSeat:    return 0.5
        case .queueFull: return 3.0
        case .dupOrder:  return 0
        case .verify:    return 0
        case .session:   return 0
        case .transient: return 1.5
        case .unknown:   return 1.0
        }
    }

    /// 是否应当继续轮询
    public var shouldContinue: Bool {
        switch self {
        case .dupOrder, .verify, .session: return false
        default: return true
        }
    }

    public var userMessage: String {
        switch self {
        case .soldOut:   return "余票不足，继续盯下一波"
        case .noSeat:    return "该席别不可售，已从候选中移除"
        case .queueFull: return "排队人数过多，稍后重试"
        case .dupOrder:  return "存在未完成订单，请到 12306 官网处理后再试"
        case .verify:    return "需要验证码/滑块，请手动处理"
        case .session:   return "登录已过期，请重新扫码"
        case .transient: return "网络抖动，稍后重试"
        case .unknown:   return "下单失败，继续重试"
        }
    }
}
