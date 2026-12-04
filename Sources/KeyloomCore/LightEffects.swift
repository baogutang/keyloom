import Foundation

public struct LightEffect: Identifiable, Hashable, Sendable {
    public enum Family: String, CaseIterable, Sendable {
        case plain = "常用", flow = "流动", rainbow = "彩虹", typing = "按键触发", special = "特殊"
    }
    public let id: Int
    public let name: String
    public let family: Family
    public let usesColor: Bool
    public let usesSpeed: Bool

    /// Order and count match the keyboard's own effect numbers.
    public static let all: [LightEffect] = [
        e(0, "关灯", .plain, false, false), e(1, "纯色", .plain, true, false),
        e(2, "上下渐变", .plain, true, true), e(3, "左右渐变", .plain, true, true), e(4, "呼吸", .plain, true, true),
        e(5, "浓淡横扫", .flow, true, true), e(6, "明暗横扫", .flow, true, true), e(7, "浓淡风车", .flow, true, true),
        e(8, "明暗风车", .flow, true, true), e(9, "浓淡螺旋", .flow, true, true), e(10, "明暗螺旋", .flow, true, true),
        e(11, "整体变色", .rainbow, false, true), e(12, "左右彩虹", .rainbow, false, true), e(13, "上下彩虹", .rainbow, false, true),
        e(14, "彩虹箭头", .rainbow, false, true), e(15, "彩虹扩散", .rainbow, false, true), e(16, "双心扩散", .rainbow, false, true),
        e(17, "彩虹风车", .rainbow, false, true), e(18, "彩虹螺旋", .rainbow, false, true), e(19, "双灯塔", .rainbow, false, true),
        e(20, "彩虹灯塔", .rainbow, false, true), e(21, "双风车", .rainbow, false, true), e(22, "雨滴", .flow, true, true),
        e(23, "彩色雨滴", .rainbow, false, true), e(24, "色调呼吸", .flow, true, true), e(25, "色调摇摆", .flow, true, true),
        e(26, "色调波浪", .flow, true, true), e(27, "打字热力", .typing, false, true), e(28, "数字雨", .special, false, true),
        e(29, "单键点亮（淡）", .typing, true, true), e(30, "单键点亮", .typing, true, true), e(31, "宽范围", .typing, true, true),
        e(32, "宽范围叠加", .typing, true, true), e(33, "十字", .typing, true, true), e(34, "十字叠加", .typing, true, true),
        e(35, "射线", .typing, true, true), e(36, "射线叠加", .typing, true, true), e(37, "彩色水波", .typing, false, true),
        e(38, "彩色水波叠加", .typing, false, true), e(39, "单色水波", .typing, true, true), e(40, "单色水波叠加", .typing, true, true),
        e(41, "游戏", .special, true, false), e(42, "定位键", .special, true, false),
    ]

    public static func named(_ id: Int) -> LightEffect {
        all.indices.contains(id) ? all[id] : e(id, "效果 \(id)", .special, true, true)
    }

    private static func e(_ id: Int, _ n: String, _ f: Family, _ c: Bool, _ s: Bool) -> LightEffect {
        LightEffect(id: id, name: n, family: f, usesColor: c, usesSpeed: s)
    }
}
