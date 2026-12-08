import Foundation

// MARK: - 订单

public struct OrderResult {
    public var orderId: String?
    public var waitTime: Int
    public var success: Bool
    public var message: String
    public var raw: String

    public init(orderId: String? = nil, waitTime: Int, success: Bool, message: String, raw: String) {
        self.orderId = orderId
        self.waitTime = waitTime
        self.success = success
        self.message = message
        self.raw = raw
    }}
