import Foundation
import BypassDomain

/// Cookie 持久化。
///
/// URLSession 的 HTTPCookieStorage.shared 只在进程内有效，App 一退出登录态就没了，
/// 用户每次都得重新扫码——这对抢票工具是致命的（起售前重启一次就白等了）。
/// 这里把 cookie 序列化到磁盘，启动时恢复。
public final class CookieStore {
    public static let shared = CookieStore()

    /// 存储目录由上层注入，避免传输层反向依赖持久化层。
    public var storageDir: URL?
        = FileManager.default.urls(for: .applicationSupportDirectory,
                                   in: .userDomainMask).first?
            .appendingPathComponent("BypassMac", isDirectory: true)

    private var fileURL: URL? {
        storageDir?.appendingPathComponent("cookies.json")
    }

    /// 需要持久化的 cookie 域名
    private let domains = ["12306.cn"]

    public func save() {
        let all = HTTPCookieStorage.shared.cookies ?? []
        let mine = all.filter { c in domains.contains { c.domain.contains($0) } }
        let list: [[String: Any]] = mine.compactMap { c in
            var d: [String: Any] = [
                "name": c.name, "value": c.value, "domain": c.domain, "path": c.path
            ]
            if let e = c.expiresDate { d["expires"] = e.timeIntervalSince1970 }
            d["secure"] = c.isSecure
            d["httpOnly"] = c.isHTTPOnly
            return d.isEmpty ? nil : d
        }
        guard let data = try? JSONSerialization.data(withJSONObject: list,
                                                     options: [.prettyPrinted]) else { return }
        guard let url = fileURL else { return }
        try? data.write(to: url, options: .atomic)
        // 收紧为仅所有者可读写。
        //
        // 严格说 ~/Library 已是 0700，其他用户进不来，这不是漏洞。
        // 但 cookie 里是登录凭据，按最小权限原则设为 0600 是纵深防御：
        // 一旦将来数据目录被移到别处（或被备份工具复制到共享位置），
        // 这个权限就是最后一道防线。
        try? FileManager.default.setAttributes(
            [.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// 恢复 cookie；返回恢复的数量
    @discardableResult
    public func restore() -> Int {
        guard let url = fileURL,
              let data = try? Data(contentsOf: url),
              let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return 0
        }
        var n = 0
        for d in list {
            guard let name = d["name"] as? String,
                  let value = d["value"] as? String,
                  let domain = d["domain"] as? String,
                  let path = d["path"] as? String else { continue }

            var props: [HTTPCookiePropertyKey: Any] = [
                .name: name, .value: value, .domain: domain, .path: path
            ]
            if let exp = d["expires"] as? TimeInterval {
                let date = Date(timeIntervalSince1970: exp)
                // 已过期的 cookie 不恢复
                if date < Date() { continue }
                props[.expires] = date
            }
            if d["secure"] as? Bool == true { props[.secure] = "TRUE" }
            if let c = HTTPCookie(properties: props) {
                HTTPCookieStorage.shared.setCookie(c)
                n += 1
            }
        }
        return n
    }

    public func clear() {
        guard let url = fileURL else { return }
        try? FileManager.default.removeItem(at: url)
    }
}
