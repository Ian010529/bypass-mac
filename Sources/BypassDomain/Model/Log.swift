import Foundation

// MARK: - 日志

public enum LogLevel: String, Codable {
    case info, warn, error, net
    public var mark: String {
        switch self {
        case .info: return "·"
        case .warn: return "!"
        case .error: return "×"
        case .net: return "→"
        }
    }
}

public struct LogEntry: Identifiable {
    public let id = UUID()
    public let time = Date()
    public let level: LogLevel
    public let text: String
    public var detail: String? = nil      // 原始请求/响应，供排查


    public init(level: LogLevel, text: String, detail: String? = nil) {
        self.level = level
        self.text = text
        self.detail = detail
    }}

// MARK: - 订单
