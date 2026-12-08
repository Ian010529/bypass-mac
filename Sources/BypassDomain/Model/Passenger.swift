import Foundation

// MARK: - 乘客

public struct Passenger: Identifiable, Codable, Hashable {
    public var code: String            // passenger_type: 1 成人 / 2 儿童 / 3 学生 / 4 残军
    public var name: String            // 乘客姓名
    public var idTypeCode: String      // 证件类型
    public var idNo: String            // 证件号
    public var passengerTypeName: String
    public var phone: String
    public var isSelected: Bool = false
    /// 服务端下发的人脸/风控加密串（getPassengerDTOs 的 allEncStr，160 字符）。
    /// 下单时作为 passengerTicketStr 的第 9 段，**客户端无需计算**。
    public var allEncStr: String = ""

    public var id: String { "\(name)-\(idNo)" }

    public var ticketType: String { code }

    /// passengerTicketStr 中的一段
    /// passengerTicketStr 的一段。
    ///
    /// 抓包实测字段顺序（2026-12-07 原版 Bypass）：
    ///   [0] 席别代码      O
    ///   [1] 票种          0
    ///   [2] 证件类型      1
    ///   [3] 姓名          张三
    ///   [4] 证件类型      1
    ///   [5] 证件号        4415***********115
    ///   [6] 手机号        186****0209
    ///   [7] 保留          N
    ///   [8] 风控加密串    160 字符（新版 12306 要求，缺了会被拒）
    ///
    /// 注意：姓名在证件号**之前**，与旧版文档描述不同。
    ///
    /// [2] 是**票种**（不是乘客的注册类型）：
    ///     ticket_type:{adult:"1",child:"2",student:"3",disability:"4"}
    /// 由本次订单的 purpose_codes 决定：
    ///     ADULT → 1，0X00（学生票）→ 3。
    /// 抓包实例：注册为学生(3)的乘客，买 ADULT 票时该段为 "1"。
    public func ticketStr(seat: SeatType, purposeCode: String = "ADULT",
                   encrypted: String = "") -> String {
        let enc = encrypted.isEmpty ? allEncStr : encrypted
        let ph = phone.isEmpty ? "" : phone
        let tt = Self.ticketType(for: purposeCode)
        return "\(seat.ticketCode),0,\(tt),\(name),\(idTypeCode),\(idNo),\(ph),N,\(enc)"
    }

    /// purpose_codes → passengerTicketStr 的票种段
    public static func ticketType(for purposeCode: String) -> String {
        switch purposeCode.uppercased() {
        case "0X00", "STUDENT": return "3"
        default: return "1"          // ADULT
        }
    }

    /// oldPassengerStr 中的一段
    /// oldPassengerStr 的一段。
    ///
    /// 格式：`姓名,证件类型,证件号,票种_`
    /// 末段是**票种**，必须与 passengerTicketStr 的第 3 段一致：
    ///   成人票 ADULT → 1，学生票 0X00 → 3
    /// 之前这里硬编码 "1"，学生票订单会与 passengerTicketStr 冲突，
    /// 服务端可能直接拒绝或按成人票价出票。
    public func oldStr(purposeCode: String = "ADULT") -> String {
        "\(name),\(idTypeCode),\(idNo),\(Self.ticketType(for: purposeCode))_"
    }

    /// 兼容旧调用（默认成人票）
    public var oldStr: String { oldStr() }


    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        code = c.tolerant(.code, "1")
        name = c.tolerant(.name, "")
        idTypeCode = c.tolerant(.idTypeCode, "1")
        idNo = c.tolerant(.idNo, "")
        passengerTypeName = c.tolerant(.passengerTypeName, "成人")
        phone = c.tolerant(.phone, "")
        isSelected = c.tolerant(.isSelected, false)
        allEncStr = c.tolerant(.allEncStr, "")
    }

    public init(code: String, name: String, idTypeCode: String, idNo: String, passengerTypeName: String, phone: String, isSelected: Bool = false, allEncStr: String = "") {
        self.code = code
        self.name = name
        self.idTypeCode = idTypeCode
        self.idNo = idNo
        self.passengerTypeName = passengerTypeName
        self.phone = phone
        self.isSelected = isSelected
        self.allEncStr = allEncStr
    }}

// MARK: - 抢票任务
