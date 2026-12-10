import AppKit
import KeyloomCore
import KeyloomDevice
import Observation

@Observable
final class AppModel {
    enum Page: String, CaseIterable, Identifiable {
        case keys = "按键定义", lights = "灯效设置", macros = "宏键设置", backups = "备份与恢复"
        var id: Self { self }
    }

    enum Access: Equatable {
        case offline, reading, ready
        case failed(String)
    }

    struct Notice: Equatable {
        var text: String
        var isError = false
        var id = UUID()
    }

    var page: Page = .keys
    /// The macro being edited differs from the keyboard's: leaving the page would lose it.
    var macroDirty = false
    var layer = 0
    var selected: KeyPosition?
    var macroSlot = 0
    private(set) var link: KeyboardLink = .none
    private(set) var access: Access = .offline
    /// What is on the keyboard, or the last known copy when it can't be read.
    private(set) var snapshot: KeyboardSnapshot?
    /// The oldest backup, used to mark changed keys.
    private(set) var original: KeyboardSnapshot?
    private(set) var backups: [BackupItem] = []
    private(set) var notice: Notice?
    private(set) var lightingSaved = true
    private(set) var canUndo = false
    private(set) var canRedo = false
    private(set) var reading: BatteryReading?
    private(set) var level: BatteryLevel?
    private(set) var now = Date()
    private(set) var bluetoothAccess: BluetoothBattery.Access = .allowed
    /// The latest status from the Keyloom firmware, pushed or asked for.
    private(set) var keyboardStatus: KeyboardStatus?
    private(set) var statusAt: Date?
    /// The firmware refused the status request: it is not the Keyloom firmware.
    private(set) var statusRefused = false
    /// How far a full wireless read has got, 0...1, while one is running.
    private(set) var readProgress: Double?
    private(set) var macrosSaving = false

    @ObservationIgnored let undoManager = UndoManager()
    @ObservationIgnored private lazy var channel = SettingsChannel(onStatus: { [weak self] status in
        Task { @MainActor in self?.gotStatus(status) }
    }, onProgress: { [weak self] p in
        Task { @MainActor in if self?.access == .reading { self?.readProgress = p } }
    })
    @ObservationIgnored private var checking = false
    @ObservationIgnored private var statusTriedAt: Date?
    /// Lighting shown on the keyboard but not yet saved when the connection went.
    @ObservationIgnored private var lightingUnsaved: Lighting?
    @ObservationIgnored private var monitor: PresenceMonitor?
    @ObservationIgnored private var linkCheck: Task<Void, Never>?
    @ObservationIgnored private var tail: Task<Void, Never>?
    @ObservationIgnored private var noticeTask: Task<Void, Never>?
    @ObservationIgnored private var lightTask: Task<Void, Never>?
    @ObservationIgnored private var lightSent: Lighting?
    @ObservationIgnored private var backedUp = false
    @ObservationIgnored private var smoother = BatterySmoother()
    @ObservationIgnored private lazy var bluetooth = BluetoothBattery(onPercent: { [weak self] in self?.gotBattery($0) }, onAccess: { [weak self] in self?.bluetoothAccess = $0; self?.tick() })
    @ObservationIgnored private var bluetoothRunning = false
    @ObservationIgnored private var clock: Timer?

    var canEdit: Bool { access == .ready }
    /// Goes to a page, unless that would lose an unsaved macro.
    func show(_ new: Page) {
        if page == .macros, new != .macros, macroDirty {
            let name = MacroNames.displayName(for: macroSlot, in: UserDefaults.standard.data(forKey: MacroNames.storageKey) ?? Data())
            return say(unsavedMacro(name), error: true)
        }
        page = new
    }
    /// Said when leaving a macro that is not in the keyboard yet.
    func unsavedMacro(_ name: String) -> String {
        "“\(name)”还没写进键盘，" + (canEdit ? "先点“写进键盘”或“放弃修改”。" : "\(editHint)写进键盘；不要了就点“放弃修改”。")
    }
    /// The connection failed only because the keyboard is asleep.
    private(set) var asleep = false
    /// Why editing is off right now, as the start of a short line: "…才能改".
    var editHint: String {
        switch access {
        case .reading: "正在读键盘，读完就能"
        case .failed where asleep: "键盘醒来后才能"
        case .failed where needsInputMonitoring: "打开“输入监控”权限后才能"
        default: "连上键盘后才能"
        }
    }
    /// What to do when the keyboard is asleep; the same words wherever it is said.
    static let wakeHint = "按一下键盘任意键，醒来后会自动读取。"
    /// Shown while the first full wireless read runs.
    static let firstWirelessReadHint = "无线下第一次读要 40 秒左右，以后再连只要 1 秒。"
    var status: StatusDisplay { .make(link: shownLink, reading: reading, level: level, now: now, charging: statusIsFresh && keyboardStatus?.power == .charging) }
    private var statusIsFresh: Bool { statusAt.map { now.timeIntervalSince($0) < StatusDisplay.staleAfter } ?? false }
    /// How the keyboard really talks to the Mac: with the cable in for charging it may still type over the air.
    var shownLink: KeyboardLink {
        guard link != .none, let s = keyboardStatus, s.linked, let at = statusAt,
              now.timeIntervalSince(at) < StatusDisplay.staleAfter, s.mode.link != .none else { return link }
        return s.mode.link
    }
    /// Over the air the Keyloom firmware is reached through the keyboard's own reports, which macOS
    /// opens only with Input Monitoring.
    var needsInputMonitoring: Bool { (link == .receiver || link == .bluetooth) && InputMonitoring.state != .granted }
    /// Why there is no battery number, when there is none.
    var batteryMissingReason: String {
        if link == .none { return DeviceError.notConnected.localizedDescription }
        if needsInputMonitoring { return "打开“输入监控”权限后才能读电量。" }
        if statusRefused { return "键盘用的不是 Keyloom 固件，读不到电量。" }
        if link == .bluetooth, let bluetoothProblem { return bluetoothProblem }
        if statusIsFresh, keyboardStatus?.power == .charging { return StatusDisplay.chargingHint }
        return "正在读电量，按一下键盘可更快更新。"
    }
    /// Why there is no battery number over Bluetooth, when the reason is on the Mac.
    var bluetoothProblem: String? {
        switch bluetoothAccess {
        case .allowed: nil
        case .asking: "Mac 在问能不能用蓝牙。点“允许”就能看电量。"
        case .denied: "Mac 没让 Keyloom 用蓝牙，所以看不到电量。"
        case .off: "Mac 的蓝牙关着。"
        }
    }
    var batteryHint: String? { (reading == nil ? batteryMissingReason : nil) ?? status.hint }
    /// Size of the connected keyboard's macro space, as it reported it.
    var macroCapacity: Int { snapshot?.macros.count ?? Kick75.macroBytesRange.lowerBound }
    var macros: [[MacroStep]] { snapshot.map { MacroCodec.decode($0.macros) } ?? Array(repeating: [], count: Kick75.macroSlots) }

    // MARK: Start and connection

    func start() {
        reloadBackups()
        if let file = try? BackupStore.load(BackupStore.lastRead) { snapshot = file.snapshot }
        channel.remember(snapshot)
        monitor = PresenceMonitor { [weak self] in MainActor.assumeIsolated { self?.linkMayHaveChanged() } }
        clock = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.tick()
                self?.checkStatus()
            }
        }
        clock?.tolerance = 5
        // After the Mac sleeps the reading may be old: ask again (a sleeping keyboard is not woken).
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.tick()
                self?.checkStatus(force: true)
            }
        }
        refreshLink()
    }

    /// For rendering pictures without a keyboard.
    func showSample(_ s: KeyboardSnapshot, original o: KeyboardSnapshot?, link l: KeyboardLink = .wired, access a: Access = .ready, reading r: BatteryReading? = nil) {
        snapshot = s
        original = o
        link = l
        access = a
        reading = r
        level = r.map { .next(after: nil, percent: $0.percent) }
        backups = BackupStore.list()
    }

    private func linkMayHaveChanged() {
        linkCheck?.cancel()
        linkCheck = Task {
            try? await Task.sleep(for: .milliseconds(400))
            // A 2.4G receiver can drop out for a moment: give the keyboard a while to come back before
            // forgetting its battery and undo history.
            if link != .none, Presence.link() == .none { try? await Task.sleep(for: .milliseconds(1600)) }
            if !Task.isCancelled { refreshLink() }
        }
    }

    private func refreshLink() {
        let new = Presence.link()
        let changed = new != link
        if changed {
            link = new
            statusRefused = false
            if new == .none {
                reading = nil
                level = nil
                keyboardStatus = nil
                statusAt = nil
                smoother.reset()
            }
        }
        if new != .none {
            // Nothing asked for it yet, so a sleeping keyboard is left asleep.
            let connecting = access == .offline || (changed && access != .reading)
            if connecting { connect(wakes: false) }
            if new != .wired { channel.listen() } // keep hearing what the keyboard pushes, after a dropout too
            // Over the air a connection's first answer carries the status as well.
            if !(connecting && new != .wired && access == .reading) { checkStatus(force: changed) }
        } else if access != .offline {
            access = .offline
            undoManager.removeAllActions()
            updateUndo()
            Task { await channel.disconnect() }
        }
        tick()
    }

    /// macOS's Bluetooth battery level stands in only when the Keyloom firmware's status can't be had:
    /// otherwise asking for Bluetooth access would be a needless prompt.
    private func updateBluetooth() {
        let wanted = link == .bluetooth && (needsInputMonitoring || statusRefused)
        guard wanted != bluetoothRunning else { return }
        bluetoothRunning = wanted
        if wanted { bluetooth.start() } else { bluetooth.stop() }
    }

    func connect(wakes: Bool = true) {
        guard access != .reading, link != .none else { return }
        if needsInputMonitoring {
            if InputMonitoring.state == .unknown { InputMonitoring.ask() } // macOS asks the user
            access = .failed(DeviceError.needsInputMonitoring.localizedDescription)
            return
        }
        access = .reading
        asleep = false
        backedUp = false
        enqueue { [self] in
            do {
                let s = try await channel.snapshot(wakes: wakes)
                guard link != .none else { return access = .offline }
                snapshot = s
                lightSent = s.lighting
                access = .ready
                readProgress = nil
                if let unsaved = lightingUnsaved { // a preview the connection lost before it was saved
                    lightingUnsaved = nil
                    snapshot?.lighting = unsaved
                    lightingSaved = false
                    startLightTask()
                }
                if backups.isEmpty { _ = try? BackupStore.save(s, label: "first") }
                reloadBackups()
                rememberLastRead()
            } catch {
                readProgress = nil
                asleep = (error as? DeviceError) == .asleep
                access = link != .none ? .failed(error.localizedDescription) : .offline
            }
        }
    }

    private func tick() {
        now = Date()
        updateBluetooth()
        StatusFile.write(status, reading: reading, problem: reading == nil && link != .none ? batteryMissingReason : nil)
    }

    /// Asks the keyboard for its status now and then; over the air it also pushes changes while in use.
    private func checkStatus(force: Bool = false) {
        guard link != .none, !checking, !needsInputMonitoring, !(statusRefused && !force) else { return }
        // Over the air a failed try (the keyboard asleep, say) waits as long as a success: the keyboard
        // pushes its status itself once it wakes.
        let every: TimeInterval = link == .wired ? 25 : 300
        let age = statusAt.map { Date().timeIntervalSince($0) } ?? .infinity
        let tried = statusTriedAt.map { Date().timeIntervalSince($0) } ?? .infinity
        guard force || (age >= every && tried >= every) else { return }
        checking = true
        statusTriedAt = Date()
        Task { [self] in
            defer { checking = false }
            do { gotStatus(try await channel.status()) }
            catch let e as DeviceError where e == .refused {
                statusRefused = true
                updateBluetooth()
            }
            catch {}
        }
    }

    private func gotStatus(_ s: KeyboardStatus) {
        // The keyboard sends every status twice against loss; a repeat must not count as a second sample.
        let repeated = s == keyboardStatus && (statusAt.map { Date().timeIntervalSince($0) < 3 } ?? false)
        keyboardStatus = s
        statusAt = Date()
        statusRefused = false
        if repeated, let r = reading {
            reading = BatteryReading(percent: r.percent, power: r.power, date: Date())
            return tick()
        }
        // While charging the module's number is not the battery's: show the last one from before (from the
        // last day; older says little), which the keyboard cannot report over the cable anyway.
        let defaults = UserDefaults.standard
        let lastAt = defaults.object(forKey: "lastBatteryAt") as? Date
        let lastOnBattery = lastAt.map { Date().timeIntervalSince($0) < 86400 } == true ? defaults.object(forKey: "lastBatteryPercent") as? Int : nil
        if s.power != reading?.power { // plugging in or out moves the reading at once
            smoother.reset()
            level = nil
        }
        if let percent = s.power == .charging ? lastOnBattery : s.percent {
            let shown = smoother.add(percent)
            if s.power == .battery || s.power == .full {
                defaults.set(s.power == .full ? 100 : shown, forKey: "lastBatteryPercent")
                defaults.set(Date(), forKey: "lastBatteryAt")
            }
            level = .next(after: level, percent: shown)
            reading = BatteryReading(percent: shown, power: s.power, date: Date())
        } else if s.power == .charging {
            reading = nil // charging with no number to show: the status line says so
        }
        // The keyboard is awake now: finish a connection that found it asleep.
        if case .failed = access, !needsInputMonitoring { connect(wakes: false) }
        tick()
    }

    private func gotBattery(_ percent: Int) {
        // The Keyloom firmware's own status is better: it knows about charging.
        if let statusAt, Date().timeIntervalSince(statusAt) < StatusDisplay.staleAfter { return }
        let shown = smoother.add(percent)
        level = .next(after: level, percent: shown)
        reading = BatteryReading(percent: shown, power: .unknown, date: Date())
        tick()
    }

    // MARK: Keys

    func assign(_ code: UInt16, layer: Int, at p: KeyPosition) {
        guard let old = snapshot?.code(layer: layer, p), old != code else { return }
        guard canEdit else { return say(offlineReason, error: true) }
        guard !Keycodes.forbidden.contains(code) else { return say(DeviceError.forbiddenKey.localizedDescription, error: true) }
        write(code, replacing: old, layer: layer, at: p)
    }

    private func write(_ code: UInt16, replacing old: UInt16, layer: Int, at p: KeyPosition) {
        guard canEdit, backUpOnce() else { return }
        snapshot?.set(code, layer: layer, p)
        undoManager.registerUndo(withTarget: self) { $0.write(old, replacing: code, layer: layer, at: p) }
        updateUndo()
        enqueue { [self] in
            do {
                try await channel.setKey(code, layer: layer, p)
                rememberLastRead()
            } catch {
                undoManager.removeAllActions()
                updateUndo()
                say(error.localizedDescription, error: true)
                enqueue { [self] in await reread() } // after the changes already queued, so it shows where they left the keyboard
            }
        }
    }

    func undo() { undoManager.undo(); updateUndo() }
    func redo() { undoManager.redo(); updateUndo() }

    private func updateUndo() {
        canUndo = undoManager.canUndo
        canRedo = undoManager.canRedo
    }

    func isChanged(_ p: KeyPosition, layer: Int) -> Bool {
        guard let snapshot, let original else { return false }
        return snapshot.code(layer: layer, p) != original.code(layer: layer, p)
    }

    func changedCount(layer: Int) -> Int {
        PhysicalLayout.keys.count { isChanged($0.position, layer: layer) }
    }

    // MARK: Macros

    func saveMacros(_ new: [[MacroStep]]) {
        guard canEdit else { return say(offlineReason, error: true) }
        let bytes: [UInt8]
        guard let old = snapshot?.macros else { return }
        do { bytes = try MacroCodec.encode(new, capacity: old.count) } catch { return say(error.localizedDescription, error: true) }
        guard old != bytes, backUpOnce() else { return }
        // The copy changes only once the keyboard has the macros: if the write fails, what is being
        // edited stays for another try.
        macrosSaving = true
        enqueue { [self] in
            defer { macrosSaving = false }
            do {
                try await channel.setMacros(bytes)
                snapshot?.macros = bytes
                say("宏已写进键盘")
                rememberLastRead()
            } catch {
                say(error.localizedDescription, error: true)
                enqueue { [self] in await reread() } // what the keyboard holds now; the page keeps what is being edited
            }
        }
    }

    func keysPlaying(macro slot: Int) -> [(layer: Int, key: PhysicalKey)] {
        guard let snapshot else { return [] }
        return (0..<Kick75.layers).flatMap { layer in
            PhysicalLayout.keys.filter { snapshot.code(layer: layer, $0.position) == UInt16(0x7700 + slot) }.map { (layer, $0) }
        }
    }

    // MARK: Lighting

    func setLighting(_ new: Lighting) {
        guard canEdit else { return say(offlineReason, error: true) }
        guard snapshot?.lighting != new, backUpOnce() else { return }
        snapshot?.lighting = new
        lightingSaved = false
        startLightTask()
    }

    private func startLightTask() {
        guard lightTask == nil else { return }
        lightTask = Task { [self] in
            defer { lightTask = nil }
            do {
                var idleSince = ContinuousClock.now
                while let want = snapshot?.lighting {
                    guard canEdit else { // the connection went: save once it is back
                        lightingUnsaved = want
                        return
                    }
                    if want != lightSent {
                        try await channel.previewLighting(want, from: lightSent ?? want)
                        lightSent = want
                        idleSince = .now
                    } else if idleSince.duration(to: .now) > .milliseconds(900) {
                        try await channel.saveLighting()
                        lightingSaved = true
                        rememberLastRead()
                        return
                    }
                    try await Task.sleep(for: .milliseconds(30))
                }
            } catch {
                say(error.localizedDescription, error: true)
                lightingSaved = true
                await reread()
            }
        }
    }

    /// Before quitting: saves lighting still being previewed and lets the keyboard show Caps Lock again.
    func finishUp() async {
        if !lightingSaved, canEdit { try? await channel.saveLighting() }
        await channel.disconnect()
    }

    /// Picks up changes made with the keyboard's own shortcuts.
    func refreshLighting() async {
        guard canEdit, lightTask == nil, let l = try? await channel.lighting(), lightTask == nil else { return }
        if snapshot?.lighting != l {
            snapshot?.lighting = l
            lightSent = l
        }
    }

    // MARK: Backups

    func reloadBackups() {
        backups = BackupStore.list()
        original = backups.last.flatMap { try? BackupStore.load($0.url).snapshot }
    }

    func backUpNow() {
        guard canEdit else { return say(offlineReason, error: true) }
        enqueue { [self] in
            do {
                let s = try await channel.snapshot()
                snapshot = s
                try BackupStore.save(s, label: "manual")
                reloadBackups()
                say("已备份")
            } catch { say(error.localizedDescription, error: true) }
        }
    }

    func restore(_ item: BackupItem) {
        guard canEdit else { return say(offlineReason, error: true) }
        enqueue { [self] in
            do {
                let file = try BackupStore.load(item.url)
                try BackupStore.save(try await channel.snapshot(), label: "restore")
                let after = try await channel.restore(file.snapshot)
                snapshot = after
                lightSent = after.lighting
                undoManager.removeAllActions()
                updateUndo()
                reloadBackups()
                rememberLastRead()
                say("已恢复到 \(item.date.formatted(.dateTime.month().day().hour().minute())) 的设置")
            } catch {
                say(error.localizedDescription, error: true)
                await reread()
            }
        }
    }

    func importBackup(_ url: URL) {
        do {
            try BackupStore.save(try BackupStore.load(url).snapshot, label: "import")
            reloadBackups()
            say("已导入。还没写进键盘，要用时点“恢复”。")
        } catch { say(error.localizedDescription, error: true) }
    }

    func trashBackup(_ item: BackupItem) {
        do {
            try FileManager.default.trashItem(at: item.url, resultingItemURL: nil)
            reloadBackups()
        } catch { say(error.localizedDescription, error: true) }
    }

    /// Saves the keyboard as it was before the first change of this connection.
    private func backUpOnce() -> Bool {
        guard !backedUp, let snapshot else { return true }
        do {
            let newest = backups.first.flatMap { try? BackupStore.load($0.url).snapshot }
            if newest != snapshot { try BackupStore.save(snapshot, label: "auto") }
            backedUp = true
            backups = BackupStore.list()
            return true
        } catch {
            say("备份没存成，所以没有修改键盘。\(error.localizedDescription)", error: true)
            return false
        }
    }

    // MARK: Helpers

    var offlineReason: String {
        switch access {
        case .reading: "正在读键盘，读完就能改。"
        case let .failed(why): asleep ? "键盘在休眠。" + Self.wakeHint : why
        default: link == .none ? DeviceError.notConnected.localizedDescription : "正在连接键盘，稍等一下。"
        }
    }

    func say(_ text: String, error: Bool = false) {
        notice = Notice(text: text, isError: error)
        noticeTask?.cancel()
        noticeTask = Task {
            try? await Task.sleep(for: .seconds(error ? 6 : 2.5))
            if !Task.isCancelled { notice = nil }
        }
    }

    private func reread() async {
        guard let s = try? await channel.snapshot() else { return }
        snapshot = s
        lightSent = s.lighting
    }

    private func rememberLastRead() {
        if let snapshot { BackupStore.saveLastRead(snapshot) }
    }

    /// Keyboard work runs one piece at a time, in order.
    private func enqueue(_ work: @escaping () async -> Void) {
        let previous = tail
        tail = Task {
            await previous?.value
            await work()
        }
    }
}
