import Foundation

/// 账号信息（`/otn/index/initMy12306Api`）。
///
/// 抓包实测字段（#154 / #1402）：
///   user_name      张三
///   user_regard    先生,下午好！        ← 问候语，含姓氏称谓
///   member_level   2                    ← 会员等级
///   user_status    1
///   qr_code_url    Y                    ← 是否支持扫码
///   id_type_code   1
///   country        CHN
public struct AccountInfo: Codable, Hashable {
    public var userName: String
    public var regard: String
    public var memberLevel: String
    public var userStatus: String
    public var country: String
    public var idTypeCode: String
    public var supportsQR: Bool
    public var needEdit: Bool

    public init(userName: String = "", regard: String = "",
                memberLevel: String = "", userStatus: String = "",
                country: String = "", idTypeCode: String = "",
                supportsQR: Bool = false, needEdit: Bool = false) {
        self.userName = userName
        self.regard = regard
        self.memberLevel = memberLevel
        self.userStatus = userStatus
        self.country = country
        self.idTypeCode = idTypeCode
        self.supportsQR = supportsQR
        self.needEdit = needEdit
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        userName = c.tolerant(.userName, "")
        regard = c.tolerant(.regard, "")
        memberLevel = c.tolerant(.memberLevel, "")
        userStatus = c.tolerant(.userStatus, "")
        country = c.tolerant(.country, "")
        idTypeCode = c.tolerant(.idTypeCode, "")
        supportsQR = c.tolerant(.supportsQR, false)
        needEdit = c.tolerant(.needEdit, false)
    }
}
