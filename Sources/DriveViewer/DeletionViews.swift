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
                    Text(browser.activity).font(.headline)
                    Text(browser.activityPath).lineLimit(2).truncationMode(.middle)
                        .foregroundStyle(Color.muted).multilineTextAlignment(.center)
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
                Button("Discard all") {
                    browser.plan = DeletionPlan()
                    browser.reviewing = false
                }
            }
            HStack {
                Spacer()
                Button("Cancel") { browser.reviewing = false }.keyboardShortcut(.cancelAction)
                Button("Apply", role: .destructive) {
                    Task { await browser.applyChanges() }
                }.buttonStyle(ApplyStyle()).disabled(browser.plan.ids.isEmpty)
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
                        copyToPasteboard(report.errors.joined(separator: "\n\n"))
                    }
                }
                Spacer()
                Button("Done", action: dismiss).keyboardShortcut(.defaultAction)
            }
        }
    }
}

struct ScanBalance: Equatable {
    let total: Int64
    let deduction: Int64?
    var remaining: Int64? { deduction.map { total - $0 } }
}

struct BalanceView: View {
    let balance: ScanBalance
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 8) {
            Text(bytes(balance.total))
                .contentTransition(.rollingBytes(balance.total))
            if let amount = balance.deduction, let remaining = balance.remaining {
                Group {
                    Text("−")
                    Text(bytes(amount))
                        .contentTransition(.rollingBytes(amount))
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    Text("=")
                    Text(bytes(remaining))
                        .contentTransition(.rollingBytes(remaining))
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
                .foregroundStyle(Color.savings)
            }
        }
        .font(.system(size: 19, weight: .semibold).monospacedDigit())
        .lineLimit(1).minimumScaleFactor(0.7)
        .accessibilityElement(children: .combine)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.28), value: balance)
        .help(balance.deduction == nil ? "Total for the entire scan" : "Full scan minus estimated savings after Apply. Values are rounded.")
    }
}

private struct ApplyStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.fontWeight(.semibold)
            .foregroundStyle(enabled ? Color(hex: 0x062818) : Color.muted)
            .frame(minWidth: 84, minHeight: 32)
            .background(enabled ? Color.applyGreen : Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            .opacity(configuration.isPressed ? 0.75 : 1)
            .contentShape(Rectangle())
    }
}

struct CleanupBar: View {
    let browser: Browser

    var body: some View {
        let target = browser.pathTarget
        let pending = !browser.plan.ids.isEmpty
        HStack(spacing: 10) {
            BalanceView(balance: browser.balance)
            Spacer(minLength: 0)
            if browser.tree.canDelete(target), browser.plan.covering(target, in: browser.tree) == nil {
                Button("Delete…") { browser.requestDelete(target) }
                    .help("Queue deletion of " + browser.tree.entries[target].name)
            }
            if pending {
                Button("\(browser.plan.ids.count) pending") { browser.reviewing = true }
                    .buttonStyle(.plain).foregroundStyle(Color.savings).help("Review pending deletions")
            }
            HStack(spacing: 8) {
                Button("Undo") { browser.plan.undo() }
                Button("Discard all") { browser.plan = DeletionPlan() }
                Button("Apply") { browser.reviewing = true }
                    .buttonStyle(ApplyStyle())
                    .help("Review pending deletions before applying them")
            }.disabled(!pending)
        }
        .disabled(browser.applying)
        .padding(.horizontal, 20).frame(height: 64).background(Color.panel)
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
