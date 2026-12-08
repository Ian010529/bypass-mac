import Foundation

/// 调试开关。放在 Domain 以便各层都能读到，
/// 由入口根据命令行参数置位。
public enum DebugFlags {
    public nonisolated(unsafe) static var skipLogin = false
}
