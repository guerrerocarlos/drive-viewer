import DriveViewerCore
import SwiftUI

struct DeletePrompt: Identifiable {
    let id: Int
}

struct DeleteReview: View {
    @Bindable var browser: Browser

    var body: some View {
        Group {
            if let report = browser.cleanupReport {
                CleanupSummary(report: report, dismiss: browser.dismissReview)
            } else if browser.applying {
                VStack(spacing: 14) {
                    ProgressView()
                    Text(browser.activity)
                }.frame(height: 170)
            } else if let locks = browser.lockReview {
                VStack(alignment: .leading, spacing: 14) {
                    Label("Locked files (\(locks.ids.count.formatted()))", systemImage: "lock.fill")
                        .font(.title2.bold())
                    Text("Nothing has been deleted yet. Choose whether to unlock and delete the files below or keep them. Both choices permanently delete the other eligible items in your selection and bypass Trash.")
                        .fixedSize(horizontal: false, vertical: true)
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            ForEach(locks.ids, id: \.self) { id in
                                Text(browser.tree.url(of: id).path).font(.callout).textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                                Divider()
                            }
                        }
                    }.frame(height: 220)
                    HStack {
                        Button("Cancel", action: browser.dismissReview).keyboardShortcut(.cancelAction)
                        Spacer()
                        Button("Skip locked files") { Task { await browser.applyChanges(.skip) } }
                        Button("Unlock and delete", role: .destructive) {
                            Task { await browser.applyChanges(.unlock) }
                        }.buttonStyle(.borderedProminent).tint(.red)
                    }
                }
            } else {
                review
            }
        }
        .padding(24).frame(width: 580)
        .interactiveDismissDisabled(browser.applying)
    }

    private var review: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Pending deletions").font(.title2.bold())
            Text(
                "Apply permanently deletes the listed items and their contents. They will bypass Trash. This cannot be undone."
            )
            .fixedSize(horizontal: false, vertical: true)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(browser.plan.ids, id: \.self) { id in
                        HStack {
                            Image(systemName: browser.tree.entries[id].icon).foregroundStyle(Color.muted)
                            Text(browser.tree.url(of: id).path)
                                .font(.callout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                            Spacer()
                            Text(bytes(browser.tree.entries[id].bytes)).monospacedDigit().fixedSize()
                            Button("Undo") {
                                browser.plan.remove(id)
                                if browser.plan.ids.isEmpty { browser.reviewing = false }
                            }
                        }
                        Divider()
                    }
                }
            }.frame(maxHeight: 280)
            HStack {
                Text(
                    "\(browser.plan.ids.count) pending · \(bytes(browser.plan.estimate(in: browser.tree))) estimated"
                )
                .foregroundStyle(Color.muted)
                Spacer()
                Button("Clear All") {
                    browser.plan = DeletionPlan()
                    browser.reviewing = false
                }
            }
            HStack {
                Spacer()
                Button("Cancel") { browser.reviewing = false }.keyboardShortcut(.cancelAction)
                Button("Apply", role: .destructive) {
                    Task { await browser.applyChanges() }
                }.buttonStyle(.borderedProminent).tint(.red).disabled(browser.plan.ids.isEmpty)
            }
        }
    }
}

private struct CleanupSummary: View {
    let report: CleanupReport
    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(report.errors.isEmpty ? "Cleanup complete" : "Some items were kept").font(.title2.bold())
            Text("Files removed  \(report.files.formatted())    ·    Folders removed  \(report.folders.formatted())")
            if let delta = report.freeChange {
                Text("Drive free space change  \(delta < 0 ? "−" : "+")\(bytes(abs(delta)))")
                    .font(.headline).monospacedDigit().foregroundStyle(Color.mint)
                Text("Measured across the whole drive. Other activity can affect this amount.")
                    .font(.callout).foregroundStyle(Color.muted)
            } else {
                Text("Drive free space change unavailable.")
            }
            if let refresh = report.refresh { Text(refresh) }
            if !report.errors.isEmpty {
                Text("Failed items (\(report.errors.count.formatted()))").font(.headline)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(report.errors.indices, id: \.self) { index in
                            Text(report.errors[index]).font(.callout).textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                            Divider()
                        }
                    }
                }.frame(height: 220)
            }
            HStack {
                if !report.errors.isEmpty {
                    Button("Copy failures") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(report.errors.joined(separator: "\n\n"), forType: .string)
                    }
                }
                Spacer()
                Button("Done", action: dismiss).keyboardShortcut(.defaultAction)
            }
        }
    }
}

struct FreeSpace: View {
    let browser: Browser
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    // Keep the last megabyte visible even on multi-terabyte volumes.
    private func capacity(_ amount: Int64) -> String {
        guard amount >= 1_000_000_000 else { return bytes(amount) }
        return (Double(amount) / 1e9).formatted(.number.precision(.fractionLength(3))) + " GB"
    }

    var body: some View {
        let estimate = browser.plan.estimate(in: browser.tree)
        let pending = !browser.plan.ids.isEmpty
        HStack(spacing: 6) {
            Image(systemName: "internaldrive")
            if let free = browser.free {
                let projected = free + estimate
                Text(capacity(projected)).monospacedDigit().fontWeight(.semibold)
                    .foregroundStyle(pending ? Color.mint : Color.ice)
                    .contentTransition(.numericText(value: Double(projected)))
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.65), value: projected)
                Text(pending ? "projected free" : "free")
                if pending {
                    Text("·  \(capacity(free)) free now").monospacedDigit()
                        .contentTransition(.numericText(value: Double(free)))
                }
            } else {
                Text("Free space unavailable")
            }
            if pending {
                Text("+\(bytes(estimate)) est.").monospacedDigit().foregroundStyle(Color.mint)
                    .contentTransition(.numericText(value: Double(estimate)))
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.65), value: estimate)
            }
        }
        .fixedSize()
        .task(id: browser.tree.id) {
            while !Task.isCancelled {
                await browser.updateSpace()
                do { try await Task.sleep(for: .seconds(10)) } catch { return }
            }
        }
    }
}

/// Native buttons and the canvas do not always take keyboard focus on click.
/// Handle both Mac Delete keys only in the explorer's own window, outside editors.
struct DeleteKeyHandler: NSViewRepresentable {
    let browser: Browser

    final class KeyView: NSView {
        var monitor: Any?
        var browser: Browser?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let window = self.window, event.window === window,
                    window.attachedSheet == nil, !(window.firstResponder is NSTextView),
                    event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
                    event.keyCode == 51 || event.keyCode == 117,
                    let browser = self.browser, !browser.overGroup, browser.deletionError == nil
                else { return event }
                if !event.isARepeat { browser.requestDelete(browser.focus) }
                return nil
            }
        }
    }

    func makeNSView(context: Context) -> KeyView { KeyView() }
    func updateNSView(_ view: KeyView, context: Context) { view.browser = browser }
}
