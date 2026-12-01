import AppKit
import Observation
import SwiftUI

@MainActor
@Observable
final class SettingsModel {
    enum Probe: Equatable {
        case idle
        case running
        case ok(String)
        case failed(String)
    }

    var probe: Probe = .idle
    var health: HealthSnapshot = .unknown
    var trusted = false

    func test(_ settings: AppSettings) async {
        probe = .running
        guard let client = settings.client() else {
            probe = .failed("地址无效")
            return
        }
        let snapshot = await client.health()
        health = snapshot
        if !snapshot.reachable {
            probe = .failed("连不上 \(settings.baseURL)")
        } else if !snapshot.ready {
            probe = .failed("网关在线，但模型尚未就绪")
        } else {
            probe = .ok("已连接 · \(snapshot.model) · v\(snapshot.version)")
        }
    }
}

struct SettingsView: View {
    var settings: AppSettings
    var settingsModel: SettingsModel

    var body: some View {
        Form {
            Section("服务器") {
                TextField("地址", text: binding(\.baseURL), prompt: Text("http://homelab:8787"))
                    .textFieldStyle(.roundedBorder)
                SecureField("访问令牌（可选）", text: binding(\.token), prompt: Text("Bearer token"))
                    .textFieldStyle(.roundedBorder)

                HStack(spacing: 10) {
                    Button("测试连接") {
                        Task { await settingsModel.test(settings) }
                    }
                    .disabled(settingsModel.probe == .running)

                    probeLabel
                }

                Text("地址指向 homelab 上的 gateway；用 Tailscale 的 MagicDNS 名字可以在外网直接连。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("行为") {
                Picker("默认动作", selection: binding(\.defaultAction)) {
                    ForEach(Action.allCases) { action in
                        Text(action.title).tag(action)
                    }
                }
                Picker("翻译目标语言", selection: binding(\.targetLang)) {
                    ForEach(LanguageCatalog.names, id: \.code) { entry in
                        Text(entry.label).tag(entry.code)
                    }
                }
                Toggle("选中文字后自动显示工具栏", isOn: binding(\.autoShowOnSelection))
                Toggle("朗读优先使用服务器语音", isOn: binding(\.useServerTTS))
                Toggle("用剪贴板兜底读取选区", isOn: binding(\.clipboardFallback))

                Text("剪贴板兜底会在不支持辅助功能选区的应用里模拟一次 ⌘C，并在之后恢复原来的剪贴板内容。默认关闭。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("权限") {
                HStack(spacing: 8) {
                    Circle()
                        .fill(settingsModel.trusted ? Color.green : Color.orange)
                        .frame(width: 7, height: 7)
                    Text(settingsModel.trusted ? "已获得辅助功能权限" : "尚未获得辅助功能权限")
                    Spacer()
                    Button(settingsModel.trusted ? "重新检查" : "打开系统设置") {
                        if settingsModel.trusted {
                            settingsModel.trusted = SelectionReader.isTrusted
                        } else {
                            SelectionReader.requestTrust()
                            openAccessibilitySettings()
                        }
                    }
                }

                Text("读取选区、替换原文和系统级快捷键都依赖「辅助功能」。应用重新构建后签名变化，可能需要重新勾选一次。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("快捷键") {
                LabeledContent("翻译选区", value: "⌃⌥T")
                LabeledContent("解释选区", value: "⌃⌥E")
                LabeledContent("朗读选区", value: "⌃⌥R")
            }

            Section("关于") {
                LabeledContent("Glint", value: appVersion)
                LabeledContent("网关版本", value: settingsModel.health.version)
                LabeledContent("模型", value: settingsModel.health.model)
                LabeledContent("服务器语音", value: settingsModel.health.tts ? "已启用" : "未启用")
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .background(GlassBackground(cornerRadius: 0).ignoresSafeArea())
        .frame(width: 480, height: 580)
        .onAppear {
            settingsModel.trusted = SelectionReader.isTrusted
            Task { await settingsModel.test(settings) }
        }
        .onReceive(
            NotificationCenter.default.publisher(
                for: NSApplication.didBecomeActiveNotification
            )
        ) { _ in
            settingsModel.trusted = SelectionReader.isTrusted
        }
    }

    /// Two-way binding without `@Bindable`, which needs Xcode's macro plugin.
    private func binding<T>(_ keyPath: ReferenceWritableKeyPath<AppSettings, T>) -> Binding<T> {
        Binding(
            get: { settings[keyPath: keyPath] },
            set: { settings[keyPath: keyPath] = $0 }
        )
    }

    @ViewBuilder
    private var probeLabel: some View {
        switch settingsModel.probe {
        case .idle:
            EmptyView()
        case .running:
            ProgressView().controlSize(.small)
        case .ok(let message):
            Label(message, systemImage: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(.green)
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(.orange)
        }
    }

    private var appVersion: String {
        // bundle-app.sh writes GlintBuildVersion from git describe, so the row
        // names the exact commit; the short version is only the release line.
        let info = Bundle.main.infoDictionary
        if let build = info?["GlintBuildVersion"] as? String, !build.isEmpty {
            return build
        }
        return info?["CFBundleShortVersionString"] as? String ?? "dev"
    }

    private func openAccessibilitySettings() {
        let url = URL(
            string:
                "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        )
        if let url { NSWorkspace.shared.open(url) }
    }
}

@MainActor
final class SettingsWindowController: NSWindowController {
    init(settings: AppSettings, model: SettingsModel) {
        let hosting = NSHostingController(
            rootView: SettingsView(settings: settings, settingsModel: model)
        )
        let window = NSWindow(contentViewController: hosting)
        window.title = "Glint"
        window.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 480, height: 580))
        super.init(window: window)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not supported") }

    func show() {
        window?.center()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
