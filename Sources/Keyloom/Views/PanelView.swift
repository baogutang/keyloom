import AppKit
import KeyloomCore
import KeyloomDevice
import ServiceManagement
import SwiftUI

/// What opens from the menu bar.
struct PanelView: View {
    let model: AppModel
    let openWindow: () -> Void
    @State private var startsAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    var body: some View {
        let s = model.status
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Text("Kick75").font(.system(size: 15, weight: .heavy))
                Spacer()
                LightView(light: s.light, size: 10)
                Text(s.state).font(.system(size: 13)).foregroundStyle(Theme.secondary)
            }
            if let percent = s.percent {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text("\(percent)").font(.system(size: 44, weight: .heavy)).monospacedDigit()
                        Text("%").font(.system(size: 20, weight: .bold)).foregroundStyle(Theme.secondary)
                    }
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Theme.fill)
                            Capsule().fill(Color(nsColor: s.light.color.nsColor)).frame(width: max(8, geo.size.width * CGFloat(percent) / 100))
                        }
                    }
                    .frame(height: 8)
                }
                .opacity(s.isDimmed ? 0.5 : 1)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("电量百分之 \(percent)")
            }
            VStack(spacing: 8) {
                row("连接方式") { HStack(spacing: 5) { LinkIcon(link: s.link); Text(s.link.name) } }
                if s.updated != "—" { row("上次更新") { Text(s.updated) } }
            }
            if let hint = hintText(for: s) {
                Text(hint).font(.system(size: 12)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if model.link == .bluetooth, model.bluetoothAccess == .denied {
                Button("打开蓝牙权限设置") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth")!)
                }
                .buttonStyle(PlainActionStyle(prominent: true, small: true))
            }
            if model.needsInputMonitoring {
                Button("打开输入监控设置") { NSWorkspace.shared.open(URL(string: InputMonitoring.settingsURL)!) }
                    .buttonStyle(PlainActionStyle(prominent: true, small: true))
            }
            if let loginError {
                Text(loginError).font(.system(size: 11)).foregroundStyle(Theme.danger).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            VStack(spacing: 2) {
                PanelButton(title: "打开 Keyloom", symbol: "keyboard", action: openWindow)
                PanelButton(title: "登录时自动启动", symbol: startsAtLogin ? "checkmark.square.fill" : "square", action: toggleLogin)
                PanelButton(title: "退出 Keyloom", symbol: "power") { NSApp.terminate(nil) }
            }
            .padding(.horizontal, -8)
        }
        .foregroundStyle(Theme.text)
        .padding(18)
        .frame(width: 270)
        .onAppear {
            startsAtLogin = SMAppService.mainApp.status == .enabled
            loginError = nil
        }
    }

    private func hintText(for s: StatusDisplay) -> String? {
        if s.percent == nil, s.link != .none { return model.batteryMissingReason }
        // Only the Bluetooth battery service is used here, and it cannot tell charging apart.
        if s.percent == 100, s.link == .bluetooth, model.reading?.power == .unknown {
            if let base = model.batteryHint { return "\(base) 充电时会一直显示 100%。" }
            return "充电时会一直显示 100%。"
        }
        return model.batteryHint
    }

    private func row(_ title: String, @ViewBuilder value: () -> some View) -> some View {
        HStack {
            Text(title).foregroundStyle(Theme.secondary)
            Spacer()
            value()
        }
        .font(.system(size: 13))
    }

    private func toggleLogin() {
        do {
            if startsAtLogin { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() }
            loginError = nil
        } catch {
            let msg = "登录时启动没有设成：\(error.localizedDescription)"
            loginError = msg
            model.say(msg, error: true)
        }
        startsAtLogin = SMAppService.mainApp.status == .enabled
    }
}

private struct PanelButton: View {
    let title: String
    let symbol: String
    let action: () -> Void
    @State private var hovering = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol).frame(width: 18).foregroundStyle(Theme.secondary)
                Text(title).fontWeight(.semibold)
                Spacer()
            }
            .font(.system(size: 13))
            .padding(.horizontal, 8)
            .frame(height: 30)
            .background(hovering ? Theme.text.opacity(0.08) : .clear, in: .rect(cornerRadius: 7))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}
