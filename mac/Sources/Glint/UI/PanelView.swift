import Combine
import SwiftUI

struct PanelView: View {
    var model: PanelModel
    var settings: AppSettings

    @StateObject private var layout = PanelLayout()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.hasResult {
                resultHeader
                Rectangle()
                    .fill(.primary.opacity(0.08))
                    .frame(height: 1)
                resultBody
                if model.capabilities.isStub, !model.needsPermission {
                    Label(
                        "网关未连接真实模型，上面只是占位文本",
                        systemImage: "exclamationmark.triangle"
                    )
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                }
            } else {
                toolbar
            }
        }
        .padding(14)
        .frame(width: settings.panelWidth, alignment: .leading)
        .background(
            GeometryReader { proxy in
                Color.clear.preference(key: PanelHeightKey.self, value: proxy.size.height)
            }
            .allowsHitTesting(false)
        )
        // The panel is borderless, so it has no title bar to grab. A drag layer
        // behind the content turns every blank spot — padding, toolbar gaps —
        // into a handle, while buttons and selectable text keep their clicks.
        .background(
            Color.clear
                .contentShape(Rectangle())
                .gesture(WindowDragGesture())
        )
        .onPreferenceChange(PanelHeightKey.self) { height in
            model.measure(height: height)
        }
        .animation(.smooth(duration: 0.18), value: model.hasResult)
    }

    // MARK: - Compact toolbar

    private var toolbar: some View {
        HStack(spacing: 5) {
            // Order follows how people actually use it: the two model actions,
            // then straight to speech, then the editor-ish one.
            ForEach([Action.translate, .explain], id: \.self) { action in
                actionButton(action)
            }

            Button {
                model.speakSelection()
            } label: {
                Label("朗读", systemImage: "speaker.wave.2")
                    .labelStyle(.titleAndIcon)
                    .font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(.glass)
            .help("朗读选中的文字")

            actionButton(.rewrite)

            Spacer(minLength: 2)

            GlassIconButton(symbol: "xmark", help: "关闭") {
                model.close()
            }
        }
    }

    private func actionButton(_ action: Action) -> some View {
        Button {
            model.run(action)
        } label: {
            Label(action.title, systemImage: action.symbol)
                .labelStyle(.titleAndIcon)
                .font(.system(size: 12, weight: .medium))
        }
        .buttonStyle(.glass)
        .help("\(action.title)选中的文字")
    }

    // MARK: - Result

    private var resultHeader: some View {
        HStack(spacing: 8) {
            Text(model.needsPermission ? "需要权限" : model.action.title)
                .font(.system(size: 12, weight: .semibold))


            if model.isRunning {
                ProgressView()
                    .controlSize(.mini)
                    .scaleEffect(0.7)
            } else if let latency = model.lastLatencyMS {
                Text("\(latency) ms")
                    .font(.system(size: 10.5).monospacedDigit())
                    .foregroundStyle(.tertiary)
            }

            Spacer(minLength: 6)

            if model.needsPermission {
                Button("打开系统设置") {
                    model.openPermissionSettings()
                }
                .buttonStyle(.glassProminent)
                .controlSize(.small)
                .font(.system(size: 11.5, weight: .medium))
            } else {
                GlassIconButton(symbol: "doc.on.doc", help: "复制结果") {
                    model.copyResult()
                }
                GlassIconButton(symbol: "arrow.uturn.backward", help: "替换选中的文字") {
                    model.replace()
                }
                GlassIconButton(symbol: "speaker.wave.2", help: "朗读") {
                    model.speakResult()
                }
                GlassIconButton(symbol: "arrow.clockwise", help: "重新生成") {
                    model.retry()
                }
            }
            GlassIconButton(symbol: "xmark", help: "关闭") {
                model.close()
            }
        }
    }

    /// Height of the text itself, measured once per layout at a fixed width.
    /// The panel's height derives from this, never the other way round, so the
    /// window and its content cannot chase each other.
    private var textView: some View {
        Text(displayText)
            .font(.system(size: 13.5))
            .lineSpacing(3.5)
            .foregroundStyle(model.errorText == nil ? .primary : Color.red)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .background(
                GeometryReader { proxy in
                    Color.clear.preference(
                        key: ContentHeightKey.self, value: proxy.size.height
                    )
                }
            )
    }

    private var resultBody: some View {
        let visible = min(max(layout.bodyHeight, 20), 340)
        return Group {
            if layout.bodyHeight > 340 {
                ScrollView(.vertical) { textView }
                    .scrollIndicators(.automatic)
            } else {
                textView
            }
        }
        .frame(height: visible)
        .onPreferenceChange(ContentHeightKey.self) { height in
            guard abs(height - layout.bodyHeight) > 0.5 else { return }
            layout.bodyHeight = height
            model.requestResize?()
        }
    }

    private var displayText: String {
        if let error = model.errorText { return error }
        if !model.result.isEmpty { return model.result }
        return model.action.placeholder
    }
}

/// Small, round glass control. `contentTransition` keeps the icon swap tidy
/// when speech starts or stops.
struct GlassIconButton: View {
    let symbol: String
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.glass)
        .controlSize(.small)
        .help(help)
        .opacity(0.9)
    }
}

/// Local view state kept in an ObservableObject because the SwiftUI `@State`
/// macro is unavailable with a Command Line Tools-only toolchain.
@MainActor
final class PanelLayout: ObservableObject {
    @Published var bodyHeight: CGFloat = 0
}
