import Foundation

struct AppConfig: Codable, Equatable {
    var instances: [GitLabInstance]
    var clone: CloneSettings
    // 监控相关字段在下一份 plan 加入,这里预留键以便兼容
    // (写入时不输出,但读取时若有可忽略)

    static let defaultEmpty = AppConfig(
        instances: [],
        clone: CloneSettings()
    )
}
