import Foundation
import KeyloomCore
import KeyloomDevice

/// `Keyloom --check` reads the keyboard; `--check-write` also writes small test values and puts everything back.
enum DeviceCheck {
    static func run(write: Bool) async -> Int32 {
        let channel = SettingsChannel()
        do {
            print("link:", Presence.link().rawValue)
            let start = Date()
            let before = try await channel.snapshot()
            print("read everything: \(Int(Date().timeIntervalSince(start) * 1000)) ms")
            print("lighting:", before.lighting)
            print("macros:", MacroCodec.decode(before.macros).filter { !$0.isEmpty }.count, "in use")
            let t = Date()
            do {
                let s = try await channel.status()
                print("status: \(s.mode) linked \(s.linked) power \(s.power) percent \(s.percent.map(String.init) ?? "-") watchdog resets \(s.watchdogResets) (\(Int(Date().timeIntervalSince(t) * 1000)) ms)")
            } catch { print("status:", error.localizedDescription) }
            guard write else { return 0 }

            let url = try BackupStore.save(before, label: "check")
            print("backup:", url.lastPathComponent)
            if let i = CommandLine.arguments.firstIndex(of: "--restore-first"), i + 1 < CommandLine.arguments.count {
                let file = try BackupStore.load(URL(filePath: CommandLine.arguments[i + 1]))
                let after = try await channel.restore(file.snapshot)
                // The macro space can differ in size between firmware versions, so compare the macros themselves.
                let same = after.keymap == file.snapshot.keymap && after.lighting == file.snapshot.lighting
                    && MacroCodec.sameMacros(after.macros, file.snapshot.macros)
                print("restored from file:", same ? "ok" : "DIFFERENT")
                return same ? 0 : 1
            }
            let spare = KeyPosition(3, 1)
            let old = before.code(layer: 7, spare)
            try await channel.setKey(0x68, layer: 7, spare)
            try await channel.setKey(old, layer: 7, spare)
            print("key write and restore: ok")

            do {
                try await channel.setKey(0x7E00, layer: 7, spare)
                print("FORBIDDEN KEY WAS ACCEPTED")
                return 1
            } catch DeviceError.forbiddenKey {
                print("forbidden key refused: ok")
            }

            var macros = MacroCodec.decode(before.macros)
            macros[15] = [.text("Keyloom"), .down(0xE3), .tap(0x06), .up(0xE3), .delay(50)]
            try await channel.setMacros(try MacroCodec.encode(macros, capacity: before.macros.count))
            let written = try await channel.snapshot()
            print("macro write:", MacroCodec.decode(written.macros)[15] == macros[15] ? "ok" : "MISMATCH")
            try await channel.setMacros(before.macros)

            for target in [0, 1, 64, 127, 200, 254] {
                var l = before.lighting
                l.brightness = target
                try await channel.previewLighting(l, from: before.lighting)
                let shown = try await channel.lighting().brightness
                print("brightness \(target) reads back \(shown)", shown == target ? "ok" : "MISMATCH")
                try await channel.previewLighting(before.lighting, from: l)
            }
            var l = before.lighting
            l.effect = 1; l.hue = 10; l.saturation = 200; l.speed = 33
            try await channel.previewLighting(l, from: before.lighting)
            print("other lighting:", try await channel.lighting())
            try await channel.previewLighting(before.lighting, from: l)

            let after = try await channel.snapshot()
            print("everything back as it was:", after == before ? "ok" : "DIFFERENT")
            await channel.disconnect()
            return after == before ? 0 : 1
        } catch {
            print("failed:", error)
            return 1
        }
    }
}
