import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let settings = AppSettings()
    private lazy var panelModel = PanelModel(settings: settings)
    private lazy var panel = PanelController(model: panelModel, settings: settings)
    private let hotKeys = HotKeyCenter()
    private let monitor = SelectionMonitor()

    private var statusItem: NSStatusItem?
    private var settingsWindow: SettingsWindowController?
    private var autoShowItem: NSMenuItem?
    private var permissionItem: NSMenuItem?
    private var themeObserver: NSObjectProtocol?

    // MARK: - Lifecycle

    func applicationDidFinishLaunching(_: Notification) {
        let args = ProcessInfo.processInfo.arguments
        let isDemo = args.contains { $0.hasPrefix("--panel-demo") }
        let isUITest = args.contains("--uitest")
        // `open -a` does not activate an accessory app, so this is the app the
        // test was launched from — a window on the current Space, unlike
        // Finder, which can live on another one.
        let launchFrontmost = NSWorkspace.shared.frontmostApplication

        buildStatusItem()
        registerHotKeys()
        startSelectionMonitor()

        if isUITest {
            Task {
                exit(
                    await UITest.run(
                        panel: panel, model: panelModel, monitor: monitor,
                        statusMenu: statusItem?.menu, backgroundApp: launchFrontmost
                    )
                )
            }
            return
        }

        if !SelectionReader.isTrusted, !isDemo {
            SelectionReader.requestTrust()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                self?.openSettings()
            }
        }

        if args.contains("--selfcheck") {
            SelfCheck.run(hotKeys: hotKeys) { report in
                print(report)
                Log.error("selfcheck\n\(report)")
            }
            return
        }

        if isDemo {
            runDemo(live: args.contains("--panel-demo-live"))
        }
    }

    func applicationDidBecomeActive(_: Notification) {
        updateStatusIcon()
    }

    func applicationWillTerminate(_: Notification) {
        monitor.stop()
        panelModel.stopSpeaking()
        if let themeObserver {
            DistributedNotificationCenter.default.removeObserver(themeObserver)
        }
    }

    // MARK: - Status item

    private func buildStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem = item
        updateStatusIcon()
        if let button = item.button {
            button.toolTip = "Glint · 选中文字后按 ⌃⌥T"
        }
        // A colour mark cannot be a template image: light and dark menu bars
        // need different ink. Swap the asset when the system theme changes.
        themeObserver = DistributedNotificationCenter.default.addObserver(
            forName: NSNotification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.updateStatusIcon() }
        }

        let menu = NSMenu()
        menu.delegate = self
        menu.addItem(menuItem("翻译选区", #selector(translateSelection), HotKeyCenter.translate))
        menu.addItem(menuItem("解释选区", #selector(explainSelection), HotKeyCenter.explain))
        menu.addItem(menuItem("朗读选区", #selector(readSelection), HotKeyCenter.readAloud))
        menu.addItem(.separator())

        let auto = menuItem("选中后自动显示", #selector(toggleAutoShow), nil)
        auto.state = settings.autoShowOnSelection ? .on : .off
        autoShowItem = auto
        menu.addItem(auto)

        menu.addItem(.separator())
        let permission = NSMenuItem(title: "辅助功能：未授权", action: #selector(requestPermission), keyEquivalent: "")
        permission.target = self
        permissionItem = permission
        menu.addItem(permission)

        menu.addItem(menuItem("设置…", #selector(openSettings), ","))
        menu.addItem(menuItem("授予辅助功能权限…", #selector(requestPermission), nil))
        menu.addItem(.separator())
        menu.addItem(menuItem("退出 Glint", #selector(quit), "q"))

        item.menu = menu
    }

    func menuWillOpen(_: NSMenu) {
        updateStatusIcon()
    }

    private func updateStatusIcon() {
        guard let button = statusItem?.button else { return }
        // The menu bar can be vibrant-dark even when the app is aqua (a dark
        // wallpaper in Light mode). The button's appearance is the one that
        // matches what the icon is drawn on; NSApp's is not.
        let isDark = button.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let name = isDark ? "MenuBarIconDark" : "MenuBarIconLight"
        if let icon = NSImage(named: name) {
            icon.isTemplate = false
            icon.size = NSSize(width: 18, height: 18)
            icon.accessibilityDescription = "Glint"
            button.image = icon
        } else {
            button.image = NSImage(
                systemSymbolName: "character.book.closed",
                accessibilityDescription: "Glint"
            )
            button.image?.isTemplate = true
        }
    }

    private func menuItem(_ title: String, _ action: Selector, _ key: String?) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key ?? "")
        item.target = self
        return item
    }

    /// Hot-key items take their chord from `HotKeyCenter.Shortcut`, so the menu
    /// shows the modifiers Carbon actually registered instead of AppKit's
    /// default ⌘.
    private func menuItem(
        _ title: String, _ action: Selector, _ shortcut: HotKeyCenter.Shortcut
    ) -> NSMenuItem {
        let item = NSMenuItem(
            title: title, action: action, keyEquivalent: shortcut.keyEquivalent
        )
        item.keyEquivalentModifierMask = shortcut.menuModifiers
        item.target = self
        return item
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        autoShowItem?.state = settings.autoShowOnSelection ? .on : .off
        let trusted = SelectionReader.isTrusted
        permissionItem?.title = trusted ? "辅助功能：已授权" : "辅助功能：未授权（点此修复）"
        permissionItem?.isEnabled = !trusted
    }

    // MARK: - Hot keys

    private func registerHotKeys() {
        hotKeys.register(HotKeyCenter.translate) { [weak self] in
            Log.info("hotkey translate")
            self?.runSelection(.translate)
        }
        hotKeys.register(HotKeyCenter.explain) { [weak self] in
            Log.info("hotkey explain")
            self?.runSelection(.explain)
        }
        hotKeys.register(HotKeyCenter.readAloud) { [weak self] in
            Log.info("hotkey read")
            self?.speakSelection()
        }
    }

    // MARK: - Selection monitor

    private func startSelectionMonitor() {
        monitor.allowClipboardFallback = { [weak self] in
            self?.settings.clipboardFallback ?? false
        }
        monitor.shouldIgnore = { [weak self] point in
            self?.panel.contains(point) ?? false
        }
        monitor.onSelection = { [weak self] selection in
            guard let self, self.settings.autoShowOnSelection else { return }
            self.show(selection: selection, action: nil)
        }
        monitor.start()
    }

    // MARK: - Actions

    @objc private func translateSelection() { runSelection(.translate) }
    @objc private func explainSelection() { runSelection(.explain) }

    @objc private func readSelection() { speakSelection() }

    @objc private func toggleAutoShow() {
        settings.autoShowOnSelection.toggle()
        autoShowItem?.state = settings.autoShowOnSelection ? .on : .off
    }

    @objc private func requestPermission() {
        SelectionReader.requestTrust()
    }

    @objc private func openSettings() {
        if settingsWindow == nil {
            settingsWindow = SettingsWindowController(
                settings: settings, model: SettingsModel()
            )
        }
        settingsWindow?.show()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    private func runSelection(_ action: Action) {
        guard requireAccessibility() else { return }
        guard let selection = currentSelection(), selection.isUseful else {
            NSSound.beep()
            Log.info("no usable selection for \(action.rawValue)")
            return
        }
        show(selection: selection, action: action)
    }

    private func speakSelection() {
        guard requireAccessibility() else { return }
        guard let selection = currentSelection(), selection.isUseful else {
            NSSound.beep()
            return
        }
        panelModel.speech.speak(
            selection.trimmed, settings: settings, client: settings.client()
        )
    }

    /// Say why nothing happened, in the panel, instead of beeping into the void.
    @discardableResult
    private func requireAccessibility() -> Bool {
        guard !SelectionReader.isTrusted else { return true }
        Log.error("selection requested without Accessibility trust")
        panelModel.presentPermissionNotice()
        panel.present(anchorAXRect: nil, fallbackPoint: NSEvent.mouseLocation)
        return false
    }

    private func currentSelection() -> TextSelection? {
        SelectionReader.read(allowClipboardFallback: settings.clipboardFallback)
    }

    private func show(selection: TextSelection, action: Action?) {
        panelModel.presentToolbar(for: selection)
        if let action { panelModel.run(action) }
        panel.present(
            anchorAXRect: selection.axRect,
            fallbackPoint: selection.fallbackPoint,
            elementAXRect: selection.elementFrame
        )
    }

    // MARK: - Demo

    private func runDemo(live: Bool) {
        let sample = TextSelection(
            text: "The quick brown fox jumps over the lazy dog.",
            axRect: nil,
            elementFrame: nil,
            fallbackPoint: nil,
            source: .accessibility
        )
        panelModel.presentToolbar(for: sample)
        if !live && !ProcessInfo.processInfo.arguments.contains("--panel-demo-toolbar") {
            panelModel.preview(
                "敏捷的棕色狐狸跳过了那只懒狗。",
                action: .translate,
                latencyMS: 214
            )
        }
        NSApp.activate(ignoringOtherApps: true)
        let screen = NSScreen.main?.visibleFrame ?? .zero
        panel.present(
            anchorAXRect: nil,
            fallbackPoint: CGPoint(x: screen.midX, y: screen.midY + 40),
            interactive: false
        )
        if live {
            panelModel.run(.translate)
        }
    }
}
