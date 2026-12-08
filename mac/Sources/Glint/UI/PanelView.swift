import Combine
import SwiftUI

struct PanelView: View {
    var model: PanelModel
    var settings: AppSettings

    @StateObject private var layout = PanelLayout()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
        // It moves the window itself: `WindowDragGesture` only drags windows
        // owned by a SwiftUI `Window` scene, and this panel is a bare
        // `NSPanel`, where the gesture receives the drag but never moves it.
        // The small threshold keeps a click with a few pixels of jitter from
        // nudging the panel; the controller anchors at the real press point,
        // so travel before recognition is not lost.
        .background(
            Color.clear
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 2)
                        .onChanged { _ in model.dragWindow?() }
                        .onEnded { _ in model.endWindowDrag?() }
                )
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

            speechButton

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

    /// Speaks the selection, or stops whatever is playing. The label and icon
    /// follow `SpeechService.Phase`, so a slow server request shows progress
    /// and a playing utterance can be stopped.
    private var speechButton: some View {
        Button {
            if model.speech.phase == .idle {
                model.speakSelection()
            } else {
                model.stopSpeaking()
            }
        } label: {
            HStack(spacing: 4) {
                SpeechGlyph(phase: model.speech.phase)
                Text(speechTitle)
                    .contentTransition(.interpolate)
            }
            .font(.system(size: 12, weight: .medium))
        }
        .buttonStyle(.glass)
        .help(model.speech.phase == .idle ? "朗读选中的文字" : "停止朗读")
        .accessibilityLabel(speechTitle)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: model.speech.phase)
    }

    /// The result header's icon-only twin of `speechButton`.
    private var speechIconButton: some View {
        Button {
            if model.speech.phase == .idle {
                model.speakResult()
            } else {
                model.stopSpeaking()
            }
        } label: {
            SpeechGlyph(phase: model.speech.phase)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.glass)
        .controlSize(.small)
        .font(.system(size: 11, weight: .semibold))
        .help(model.speech.phase == .idle ? "朗读" : "停止朗读")
        .accessibilityLabel(speechTitle)
        .opacity(0.9)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: model.speech.phase)
    }

    /// Any non-idle phase means a click cancels, so the label says so from
    /// the moment the press is acknowledged — not only once audio starts.
    private var speechTitle: String {
        model.speech.phase == .idle ? "朗读" : "停止"
    }

    // MARK: - Result

    private var resultHeader: some View {
        HStack(spacing: 8) {
            // Navigation stays at the leading edge, before the title: it
            // returns to the action toolbar rather than acting on the result.
            // The replace control keeps its slot in the action cluster, so
            // write-back survives the trip.
            if !model.needsPermission {
                GlassIconButton(symbol: "chevron.left", help: "返回操作") {
                    model.back()
                }
            }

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
                // The name says what goes where: the result replaces the
                // original. A U-turn arrow read as "undo", which is why the
                // icon is now text going into a line.
                GlassIconButton(
                    symbol: model.didReplace ? "checkmark" : "text.insert",
                    help: model.didReplace ? "已用结果替换原文" : "用结果替换原文",
                    enabled: model.canReplace
                ) {
                    model.replace()
                }
                speechIconButton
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

/// Small, round glass control for the result header's secondary actions.
struct GlassIconButton: View {
    let symbol: String
    let help: String
    var enabled = true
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
        .disabled(!enabled)
        .opacity(0.9)
    }
}

/// The speak control's icon slot. It acknowledges a press before any audio
/// exists: a spinner appears only if the wait outlives a short delay, so a
/// fast local voice does not flash one. While audio plays it uses the
/// system's own "speaking" symbol, animated by `variableColor`.
private struct SpeechGlyph: View {
    let phase: SpeechService.Phase

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var state = SpeechGlyphState()

    var body: some View {
        Group {
            if state.spinnerVisible {
                ProgressView()
                    .controlSize(.mini)
                    .scaleEffect(0.7)
            } else {
                Image(systemName: symbol)
                    .contentTransition(iconTransition)
                    .symbolEffect(
                        .variableColor.iterative,
                        isActive: phase == .speaking && !reduceMotion
                    )
            }
        }
        .frame(width: 16, height: 16)
        .task(id: phase) {
            state.spinnerVisible = false
            guard phase == .preparing else { return }
            do {
                try await Task.sleep(for: .milliseconds(150))
            } catch {
                return
            }
            state.spinnerVisible = true
        }
    }

    private var symbol: String {
        switch phase {
        case .idle, .preparing: "speaker.wave.2"
        case .speaking: "speaker.wave.3.fill"
        }
    }

    private var iconTransition: ContentTransition {
        reduceMotion ? .identity : .symbolEffect(.replace)
    }
}

/// Local view state kept in an ObservableObject because the SwiftUI `@State`
/// macro is unavailable with a Command Line Tools-only toolchain.
@MainActor
private final class SpeechGlyphState: ObservableObject {
    @Published var spinnerVisible = false
}

/// Local view state kept in an ObservableObject because the SwiftUI `@State`
/// macro is unavailable with a Command Line Tools-only toolchain.
@MainActor
final class PanelLayout: ObservableObject {
    @Published var bodyHeight: CGFloat = 0
}
