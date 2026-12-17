import Foundation

/// 雨课堂官方服务节点。四个环境共用同一套接口，仅域名不同。
/// 官方文档（学堂在线雨课堂使用手册）列出的服务环境：
/// 雨课堂 www / 荷塘 pro / 长江 changjiang / 黄河 huanghe。
struct YktSite: Identifiable, Hashable {
    let name: String
    let host: String

    var id: String { host }
    var base: String { "https://\(host)" }
}

/// 服务节点列表与解析。
enum YktSites {
    static let standard = YktSite(name: "雨课堂", host: "www.yuketang.cn")
    static let heetang = YktSite(name: "荷塘雨课堂", host: "pro.yuketang.cn")
    static let changjiang = YktSite(name: "长江雨课堂", host: "changjiang.yuketang.cn")
    static let huanghe = YktSite(name: "黄河雨课堂", host: "huanghe.yuketang.cn")

    /// 顺序即界面展示顺序。
    static let all: [YktSite] = [standard, heetang, changjiang, huanghe]

    /// 兼容历史账号：server 为空或未知时回退到主站。
    static func resolve(_ server: String?) -> YktSite {
        guard let server, !server.isEmpty else { return standard }
        let normalized = server.replacingOccurrences(of: "https://", with: "")
                               .replacingOccurrences(of: "http://", with: "")
                               .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return all.first { $0.host == normalized } ?? standard
    }

    /// 按完整 base（如 https://www.yuketang.cn）反查节点。
    static func by(base: String) -> YktSite {
        resolve(base)
    }
}
