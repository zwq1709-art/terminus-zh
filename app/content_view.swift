import SwiftUI
import UIKit

@main
struct TerminusApp: App {
    var body: some Scene { WindowGroup { ContentView() } }
}

struct ContentView: View {
    @State private var running = false
    @State private var status = "就绪"
    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 20) {
                Text("Terminus 控制台").font(.system(size: 28, weight: .bold, design: .monospaced))
                Text("内核读写 + 远程调用").font(.system(size: 13, design: .monospaced))
                Text(status).font(.system(size: 13, design: .monospaced))
                runButton("内核读写测试") { run(remoteCall: false) }
                runButton("远程调用") { run(remoteCall: true) }
            }
            .foregroundStyle(Color.white)
            .padding(24)
        }
        .preferredColorScheme(.dark)
        .onAppear {
            if automatic("--krw-only") { run(remoteCall: false) }
            else if automatic("--auto-run") { run(remoteCall: true) }
        }
    }
    private func automatic(_ argument: String) -> Bool { CommandLine.arguments.contains(argument) }
    private func runButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.system(size: 14, weight: .semibold, design: .monospaced))
            .foregroundStyle(Color.black)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(Color.white)
            .disabled(running)
            .opacity(running ? 0.55 : 1)
    }
    private func run(remoteCall: Bool) {
        guard !running else { return }
        running = true
        status = remoteCall ? "远程调用运行中…" : "内核读写启动中…"
        UIApplication.shared.isIdleTimerDisabled = true
        DemoRun(remoteCall) { success in
            DispatchQueue.main.async {
                running = false
                status = success ? (remoteCall ? "远程调用完成" : "内核读写通过") : "运行失败"
                UIApplication.shared.isIdleTimerDisabled = false
                let automaticRun = automatic("--auto-run") || automatic("--krw-only")
                if !success { if automaticRun { exit(1) }; return }
                if !remoteCall { if automatic("--krw-only") { exit(0) }; return }
                // The overlay belongs to SpringBoard, so it remains after this app exits.
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    UIApplication.shared.perform(NSSelectorFromString("suspend"))
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { exit(0) }
                }
            }
        }
    }
}
