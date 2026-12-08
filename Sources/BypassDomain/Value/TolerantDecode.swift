import Foundation

/// 容错解码：字段缺失时用默认值，而不是让整个结构解码失败。
///
/// 背景：配置与任务列表都用 Codable 落盘。Swift 合成的 decode 要求
/// 每个 key 都存在——只要新增一个字段，旧 config.json 就整体解不出，
/// `loadConfig()` 静默返回默认值，用户的任务和设置全部丢失。
/// 这里统一改成「缺了就用默认值」，保证版本升级不炸配置。
extension KeyedDecodingContainer {

    /// 取一个值；缺失/类型不符 → 用 fallback
    public func tolerant<T: Decodable>(_ key: Key, _ fallback: T) -> T {
        // Swift 的 try? 会把 T? 展平成 T?（不再嵌套成 T??），
        // 所以这里解一次包就够，不需要再 ?? fallback。
        // try? 把 T? 展平为 T?，解一次包即可
        return (try? decodeIfPresent(T.self, forKey: key)) ?? fallback
    }

    /// 取可选值；缺失/类型不符 → nil
    public func tolerantOptional<T: Decodable>(_ key: Key) -> T? {
        (try? decodeIfPresent(T.self, forKey: key)) ?? nil
    }
}
