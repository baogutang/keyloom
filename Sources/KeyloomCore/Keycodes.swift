import Foundation

public struct Keycode: Identifiable, Hashable, Sendable {
    public let code: UInt16
    /// Short text drawn on the key.
    public let label: String
    /// Full name shown in the picker and tooltips.
    public let title: String
    public var id: UInt16 { code }
}

public enum KeycodeGroup: String, CaseIterable, Identifiable, Sendable {
    case basic = "字母数字"
    case control = "功能和方向"
    case modifier = "修饰键"
    case media = "媒体和 Mac"
    case layer = "切换层"
    case light = "灯光"
    case wireless = "连接和系统"
    case macro = "宏"
    case mouse = "鼠标"
    case numpad = "数字键盘"
    public var id: String { rawValue }
}

public enum Keycodes {
    public static let none: UInt16 = 0x0000
    public static let transparent: UInt16 = 0x0001

    /// Never written to the keyboard: these put a chip into flashing mode or wipe settings on a single press.
    public static let forbidden: Set<UInt16> = [0x7C00, 0x7C01, 0x7C03, 0x7E00]

    public static let groups: [(group: KeycodeGroup, codes: [Keycode])] = [
        (.basic, letters + digits + punctuation),
        (.control, controls),
        (.modifier, modifiers),
        (.media, media),
        (.layer, layers),
        (.light, lights),
        (.wireless, wireless),
        (.macro, macros),
        (.mouse, mouse),
        (.numpad, numpad),
    ]

    public static let all: [Keycode] = groups.flatMap(\.codes)
    private static let byCode: [UInt16: Keycode] = Dictionary(all.map { ($0.code, $0) }, uniquingKeysWith: { a, _ in a })

    public static func describe(_ code: UInt16) -> Keycode {
        if let known = byCode[code] { return known }
        switch code {
        case none: return Keycode(code: code, label: "", title: "无作用")
        case transparent: return Keycode(code: code, label: "▽", title: "沿用下层")
        case 0x0100...0x1FFF:
            let base = describe(code & 0xFF)
            let mods = modifierSymbols(Int(code >> 8) & 0x1F)
            return Keycode(code: code, label: mods + base.label, title: mods + " + " + base.title)
        case 0x2000...0x3FFF:
            let base = describe(code & 0xFF)
            let mods = modifierSymbols(Int(code >> 8) & 0x1F)
            return Keycode(code: code, label: "\(base.label)/\(mods)", title: "按一下是 \(base.title)，按住是 \(mods)")
        case 0x4000...0x4FFF:
            let base = describe(code & 0xFF)
            let layer = Int(code >> 8) & 0xF
            return Keycode(code: code, label: "\(base.label)/\(layerName(layer))", title: "按一下是 \(base.title)，按住时用 \(layerName(layer)) 层")
        default:
            let hex = String(code, radix: 16, uppercase: true)
            return Keycode(code: code, label: hex, title: "未命名按键 0x\(hex)")
        }
    }

    public static func search(_ query: String) -> [Keycode] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return [] }
        let named = Set(aliases.filter { $0.key.hasPrefix(q) }.flatMap(\.value))
        return all.filter { $0.label.lowercased().contains(q) || $0.title.lowercased().contains(q) || named.contains($0.code) }
            .sorted { rank($0, q) < rank($1, q) }
    }

    /// English words people type for keys whose names don't contain them.
    private static let aliases: [String: [UInt16]] = [
        "space": [0x2C], "return": [0x28], "escape": [0x29], "bksp": [0x2A], "pageup": [0x4B], "pagedown": [0x4E],
        "up": [0x52], "down": [0x51], "left": [0x50], "right": [0x4F], "arrow": [0x52, 0x51, 0x50, 0x4F], "方向": [0x52, 0x51, 0x50, 0x4F],
        "cmd": [0xE3, 0xE7], "opt": [0xE2, 0xE6], "ctrl": [0xE0, 0xE4], "mute": [0xA8], "volume": [0xA9, 0xAA],
        "play": [0xAE], "next": [0xAB], "prev": [0xAC], "brightness": [0xBD, 0xBE],
    ]

    private static func rank(_ k: Keycode, _ q: String) -> Int {
        k.label.lowercased() == q ? 0 : k.label.lowercased().hasPrefix(q) ? 1 : 2
    }

    private static func layerName(_ n: Int) -> String {
        PhysicalLayout.shortLayerNames.indices.contains(n) ? PhysicalLayout.shortLayerNames[n] : "第 \(n) 层"
    }

    private static func modifierSymbols(_ bits: Int) -> String {
        let right = bits & 0x10 != 0 ? "右" : ""
        return right + [(1, "⌃"), (2, "⇧"), (4, "⌥"), (8, "⌘")].filter { bits & $0.0 != 0 }.map(\.1).joined()
    }

    // MARK: Tables

    private static func k(_ code: Int, _ label: String, _ title: String? = nil) -> Keycode {
        Keycode(code: UInt16(code), label: label, title: title ?? label)
    }

    private static let letters: [Keycode] = "ABCDEFGHIJKLMNOPQRSTUVWXYZ".enumerated().map { k(0x04 + $0.offset, String($0.element)) }
    private static let digits: [Keycode] = "1234567890".enumerated().map { k(0x1E + $0.offset, String($0.element)) }
    private static let punctuation: [Keycode] = [
        k(0x35, "`", "反引号 `"), k(0x2D, "-", "减号 -"), k(0x2E, "=", "等号 ="), k(0x2F, "[", "左方括号 ["),
        k(0x30, "]", "右方括号 ]"), k(0x31, "\\", "反斜杠 \\"), k(0x33, ";", "分号 ;"), k(0x34, "'", "单引号 '"),
        k(0x36, ",", "逗号 ,"), k(0x37, ".", "句号 ."), k(0x38, "/", "斜杠 /"), k(0x7E12, "~", "波浪号 ~"),
    ]
    private static let controls: [Keycode] = [
        k(0x29, "Esc", "Esc 退出"), k(0x2B, "Tab"), k(0x28, "Enter", "Enter 回车"), k(0x2C, "空格"),
        k(0x2A, "⌫", "Backspace 退格"), k(0x4C, "Del", "Delete 向后删除"), k(0x39, "Caps", "Caps Lock 大写锁定"),
        k(0x49, "Ins", "Insert"), k(0x4A, "Home"), k(0x4D, "End"), k(0x4B, "PgUp", "Page Up 上一页"), k(0x4E, "PgDn", "Page Down 下一页"),
        k(0x52, "↑", "上"), k(0x51, "↓", "下"), k(0x50, "←", "左"), k(0x4F, "→", "右"),
        k(0x46, "PrtSc", "Print Screen 截屏"), k(0x47, "ScrLk", "Scroll Lock"), k(0x48, "Pause", "Pause"), k(0x65, "菜单", "菜单键"),
    ] + (0..<12).map { k(0x3A + $0, "F\($0 + 1)") } + (0..<12).map { k(0x68 + $0, "F\($0 + 13)") }
        + [k(0x0000, "无", "无作用"), k(0x0001, "▽", "沿用下层")]
    private static let modifiers: [Keycode] = [
        k(0xE0, "⌃", "左 Control"), k(0xE1, "⇧", "左 Shift"), k(0xE2, "⌥", "左 Option / Alt"), k(0xE3, "⌘", "左 Command / Win"),
        k(0xE4, "右⌃", "右 Control"), k(0xE5, "右⇧", "右 Shift"), k(0xE6, "右⌥", "右 Option / Alt"), k(0xE7, "右⌘", "右 Command / Win"),
    ]
    private static let media: [Keycode] = [
        k(0xA8, "静音"), k(0xAA, "音量−", "音量减"), k(0xA9, "音量+", "音量加"), k(0xAE, "播放", "播放 / 暂停"),
        k(0xAC, "上一首"), k(0xAB, "下一首"), k(0xBE, "亮度−", "屏幕亮度减"), k(0xBD, "亮度+", "屏幕亮度加"),
        k(0x7E06, "调度", "Mac 调度中心"), k(0x7E07, "聚焦", "Mac 聚焦搜索"), k(0x7E08, "Siri", "Mac Siri 语音"),
        k(0x7E09, "启动台", "Mac 启动台"), k(0x7E0A, "勿扰", "Mac 勿扰模式"), k(0x7E0B, "截全屏", "Mac 截全屏"), k(0x7E0C, "截区域", "Mac 截选区"),
        k(0xB2, "计算器"), k(0xB1, "邮件"), k(0xB4, "网页搜索"), k(0xB6, "后退", "网页后退"), k(0xB7, "前进", "网页前进"),
    ]
    private static let layers: [Keycode] =
        (0..<8).map { k(0x5220 + $0, "按住 \(PhysicalLayout.shortLayerNames[$0])", "按住时用 \(PhysicalLayout.layerNames[$0]) 层") }
        + (0..<8).map { k(0x5260 + $0, "开关 \(PhysicalLayout.shortLayerNames[$0])", "按一下打开或关闭 \(PhysicalLayout.layerNames[$0]) 层") }
        + (0..<8).map { k(0x5280 + $0, "一次 \(PhysicalLayout.shortLayerNames[$0])", "下一个键用 \(PhysicalLayout.layerNames[$0]) 层") }
    private static let lights: [Keycode] = [
        k(0x7820, "灯开关", "键盘灯开关"), k(0x7821, "灯效▸", "下一个灯效"), k(0x7822, "灯效◂", "上一个灯效"),
        k(0x7827, "灯亮+", "键盘灯亮度加"), k(0x7828, "灯亮−", "键盘灯亮度减"), k(0x7823, "灯色▸", "键盘灯换颜色"), k(0x7824, "灯色◂", "键盘灯换回颜色"),
        k(0x7825, "浓度+", "颜色变浓"), k(0x7826, "浓度−", "颜色变淡"), k(0x7829, "灯速+", "灯效变快"), k(0x782A, "灯速−", "灯效变慢"),
        k(0x7E13, "侧灯+", "侧灯亮度加"), k(0x7E14, "侧灯−", "侧灯亮度减"), k(0x7E15, "侧灯效", "侧灯下一个效果"),
        k(0x7E16, "侧灯色", "侧灯下一个颜色"), k(0x7E17, "侧灯快", "侧灯变快"), k(0x7E18, "侧灯慢", "侧灯变慢"), k(0x7E11, "测灯", "按住 3 秒测试灯光"),
    ]
    private static let wireless: [Keycode] = [
        k(0x7E02, "2.4G", "切到 2.4G（按住 3 秒配对）"), k(0x7E03, "蓝牙1", "切到蓝牙 1（按住 3 秒配对）"),
        k(0x7E04, "蓝牙2", "切到蓝牙 2（按住 3 秒配对）"), k(0x7E05, "蓝牙3", "切到蓝牙 3（按住 3 秒配对）"),
        k(0x7E10, "看电量", "用侧灯显示电量"), k(0x7E0F, "自动睡", "自动睡眠开关"), k(0x7E0D, "锁Win", "锁住 Win 键"),
        k(0x7E0E, "恢复", "恢复出厂（按住 3 秒）"), k(0x7E01, "有线", "有线模式"),
    ]
    private static let macros: [Keycode] = (0..<16).map { k(0x7700 + $0, "宏\($0 + 1)", "播放宏 \($0 + 1)") }
    private static let mouse: [Keycode] = [
        k(0xD1, "左键", "鼠标左键"), k(0xD2, "右键", "鼠标右键"), k(0xD3, "中键", "鼠标中键"), k(0xD4, "侧键4", "鼠标后退"), k(0xD5, "侧键5", "鼠标前进"),
        k(0xCD, "鼠↑", "鼠标上移"), k(0xCE, "鼠↓", "鼠标下移"), k(0xCF, "鼠←", "鼠标左移"), k(0xD0, "鼠→", "鼠标右移"),
        k(0xD9, "滚↑", "滚轮向上"), k(0xDA, "滚↓", "滚轮向下"), k(0xDB, "滚←", "滚轮向左"), k(0xDC, "滚→", "滚轮向右"),
    ]
    private static let numpad: [Keycode] = [
        k(0x53, "Num", "Num Lock"), k(0x54, "小/", "小键盘 /"), k(0x55, "小*", "小键盘 *"), k(0x56, "小-", "小键盘 -"), k(0x57, "小+", "小键盘 +"),
        k(0x58, "小⏎", "小键盘回车"), k(0x63, "小.", "小键盘 ."), k(0x62, "小0", "小键盘 0"),
    ] + (0..<9).map { k(0x59 + $0, "小\($0 + 1)", "小键盘 \($0 + 1)") }
}
