import SwiftUI

/// Shows the shortcut and records a new one.
struct ShortcutField: View {
    @AppStorage(Pref.shortcut) private var stored = Shortcut.standard.stored
    @State private var monitor: Any?

    private var hotKey: HotKey { IslandController.shared.hotKey }

    var body: some View {
        let shortcut = Shortcut.load(stored)
        HStack(spacing: 8) {
            if monitor == nil, shortcut != nil, !hotKey.works {
                Text("Used by another app").font(.caption).foregroundStyle(.orange)
            }
            Button(monitor != nil ? "Type a shortcut…" : shortcut?.label ?? "Off") { monitor == nil ? record() : stop() }
                .help("Click, then press the keys. Esc cancels.")
            if shortcut != nil, monitor == nil { Button("Turn Off") { stored = "off" } }
            if stored != Shortcut.standard.stored, monitor == nil { Button("Reset") { stored = Shortcut.standard.stored } }
        }
        .onDisappear(perform: stop)
    }

    private func record() {
        hotKey.paused = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            if let s = Shortcut(event: e) { stored = s.stored; stop() } else if e.keyCode == 53 { stop() } else { NSSound.beep() }
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        hotKey.set(Shortcut.load(stored))
        hotKey.paused = false
    }
}
