import Foundation

public struct ProxySetting: Codable, Equatable {
    public enum Kind: String, Codable, CaseIterable {
        case none, http, socks5
        public var displayName: String {
            switch self {
            case .none:   return "不使用代理"
            case .http:   return "HTTP"
            case .socks5: return "SOCKS5"
            }
        }
    }
    public var kind: Kind = .none
    public var host: String = ""
    public var port: Int = 0
    public var user: String = ""
    public var password: String = ""
    /// 信任代理签发的证书（用于自建/抓包代理，会降低安全性）
    public var trustProxyCert: Bool = false

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = c.tolerant(.kind, .none)
        host = c.tolerant(.host, "")
        port = c.tolerant(.port, 0)
        user = c.tolerant(.user, "")
        password = c.tolerant(.password, "")
        trustProxyCert = c.tolerant(.trustProxyCert, false)
    }

    public var isActive: Bool { kind != .none && !host.isEmpty && port > 0 }
}
