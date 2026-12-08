import Foundation
import SwiftUI
import AppKit
import Combine

@MainActor
public final class MenuBarStatusItemController: NSObject, NSPopoverDelegate {
    private let coordinator: AgentCoordinator
    private let onOpenDashboard: () -> Void
    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var cancellables = Set<AnyCancellable>()
    private var lastRenderedSignature: String?

    public init(coordinator: AgentCoordinator, onOpenDashboard: @escaping () -> Void) {
        self.coordinator = coordinator
        self.onOpenDashboard = onOpenDashboard
        super.init()

        coordinator.services.$menuBarPrefs
            .combineLatest(coordinator.services.$hardwareSnapshot)
            .receive(on: RunLoop.main)
            .sink { [weak self] prefs, snapshot in
                MainActor.assumeIsolated {
                    self?.apply(preferences: prefs, snapshot: snapshot)
                }
            }
            .store(in: &cancellables)

        coordinator.services.startMenuBarMonitoringIfNeeded()
        apply(preferences: coordinator.services.menuBarPrefs, snapshot: coordinator.services.hardwareSnapshot)
    }

    public func teardown() {
        closePopover()
        if let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
        cancellables.removeAll()
    }

    public func closePopover() {
        popover?.performClose(nil)
    }

    private func apply(preferences: MenuBarMonitorPreferences, snapshot: HardwareSnapshot?) {
        guard preferences.isMonitorEnabled else {
            closePopover()
            if let existing = statusItem {
                NSStatusBar.system.removeStatusItem(existing)
                statusItem = nil
            }
            lastRenderedSignature = nil
            return
        }

        let item: NSStatusItem
        if let existing = statusItem {
            item = existing
        } else {
            let created = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            if let button = created.button {
                button.target = self
                button.action = #selector(togglePopover(_:))
                button.imagePosition = .imageOnly
            }
            statusItem = created
            item = created
        }

        guard let button = item.button else { return }

        let allSegments = MenuBarMetricFormatter.segments(for: preferences, snapshot: snapshot)
        let boundedSegments = boundSegmentsToMenuBarSpace(allSegments)
        let signature = boundedSegments.map { "\($0.symbolName)|\($0.text)|\($0.isSupported)" }.joined(separator: ";")
            + "#\(preferences.showMetricLabels)"

        if signature != lastRenderedSignature || button.image == nil {
            lastRenderedSignature = signature
            button.image = renderTemplateImage(segments: boundedSegments, totalRequestedCount: allSegments.count)
        }

        button.toolTip = buildTooltip(preferences: preferences, snapshot: snapshot)
    }

    @objc private func togglePopover(_ sender: AnyObject?) {
        guard let button = statusItem?.button else { return }
        let pop = ensurePopover()
        if pop.isShown {
            pop.performClose(sender)
        } else {
            NSApp.activate(ignoringOtherApps: false)
            pop.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        }
    }

    private func ensurePopover() -> NSPopover {
        if let existing = popover {
            return existing
        }
        let pop = NSPopover()
        pop.behavior = .transient
        pop.animates = true
        pop.delegate = self

        let rootView = MenuBarContentView(
            coordinator: coordinator,
            onOpenDashboard: { [weak self] in
                self?.closePopover()
                self?.onOpenDashboard()
            },
            onDismissPopover: { [weak self] in
                self?.closePopover()
            }
        )
        let hosting = NSHostingController(rootView: rootView)
        pop.contentViewController = hosting
        popover = pop
        return pop
    }

    public func popoverWillShow(_ notification: Notification) {
        coordinator.services.setMenuBarPopoverVisible(true)
    }

    public func popoverDidClose(_ notification: Notification) {
        coordinator.services.setMenuBarPopoverVisible(false)
    }

    // MARK: - Menu Bar Space Budgeting & Retina Template Rendering

    private func maximumMenuBarItemWidth() -> CGFloat {
        let screenWidth = NSScreen.main?.frame.width ?? 1440
        // Leave comfortable room for macOS Center Notch, Control Center, Clock & adjacent app icons
        return min(460, max(260, screenWidth * 0.30))
    }

    public static func boundSegments(_ segments: [MenuBarSegment], maxWidth: CGFloat) -> [MenuBarSegment] {
        guard !segments.isEmpty else { return [] }
        let font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
        var kept: [MenuBarSegment] = []
        var usedWidth: CGFloat = 8

        for seg in segments {
            let w = measureSegmentWidth(seg, font: font)
            let gap: CGFloat = kept.isEmpty ? 0 : 9
            if !kept.isEmpty && (usedWidth + gap + w > maxWidth) {
                break
            }
            kept.append(seg)
            usedWidth += gap + w
        }
        return kept
    }

    private func boundSegmentsToMenuBarSpace(_ segments: [MenuBarSegment]) -> [MenuBarSegment] {
        Self.boundSegments(segments, maxWidth: maximumMenuBarItemWidth())
    }

    private static func measureSegmentWidth(_ segment: MenuBarSegment, font: NSFont) -> CGFloat {
        let textWidth = (segment.text as NSString).size(withAttributes: [.font: font]).width
        let iconWidth: CGFloat = 14.5
        return iconWidth + 3 + ceil(textWidth)
    }

    public static func renderTemplateImage(segments: [MenuBarSegment], totalRequestedCount: Int) -> NSImage {
        let height: CGFloat = 22
        let font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
        let symConfig = NSImage.SymbolConfiguration(pointSize: 11.0, weight: .medium)

        guard !segments.isEmpty else {
            let icon = NSImage(systemSymbolName: "sparkles.rectangle.stack", accessibilityDescription: "OneMac")?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 13.0, weight: .medium))
            let width: CGFloat = 24
            let img = NSImage(size: NSSize(width: width, height: height), flipped: false) { rect in
                if let icon {
                    let s = icon.size
                    let dest = NSRect(x: (rect.width - s.width) / 2, y: (rect.height - s.height) / 2, width: s.width, height: s.height)
                    icon.draw(in: dest)
                }
                return true
            }
            img.isTemplate = true
            return img
        }

        let segmentSpacing: CGFloat = 9
        let overflowed = segments.count < totalRequestedCount
        let overflowLabel = overflowed ? "+\(totalRequestedCount - segments.count)" : nil
        let overflowWidth: CGFloat = overflowLabel.map {
            6 + ceil(($0 as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 10, weight: .semibold)]).width)
        } ?? 0

        let contentWidth = segments.enumerated().reduce(CGFloat(0)) { partial, pair in
            partial + measureSegmentWidth(pair.element, font: font) + (pair.offset > 0 ? segmentSpacing : 0)
        }
        let totalWidth = ceil(8 + contentWidth + overflowWidth)

        let image = NSImage(size: NSSize(width: totalWidth, height: height), flipped: false) { rect in
            var x: CGFloat = 4

            for (index, seg) in segments.enumerated() {
                if index > 0 {
                    x += segmentSpacing
                }
                let alpha: CGFloat = seg.isSupported ? 1.0 : 0.48

                if let sym = NSImage(systemSymbolName: seg.symbolName, accessibilityDescription: seg.kind.displayName)?
                    .withSymbolConfiguration(symConfig) {
                    let symSize = sym.size
                    let symX = x + max(0, (14 - symSize.width) / 2)
                    let symY = floor((rect.height - symSize.height) / 2)
                    sym.draw(
                        in: NSRect(x: symX, y: symY, width: symSize.width, height: symSize.height),
                        from: .zero,
                        operation: .sourceOver,
                        fraction: alpha
                    )
                }
                x += 17.5

                let attrs: [NSAttributedString.Key: Any] = [
                    .font: font,
                    .foregroundColor: NSColor.black.withAlphaComponent(alpha)
                ]
                let str = seg.text as NSString
                let size = str.size(withAttributes: attrs)
                let textY = floor((rect.height - size.height) / 2) + 0.5
                str.draw(at: NSPoint(x: x, y: textY), withAttributes: attrs)
                x += ceil(size.width)
            }

            if let overflowLabel {
                x += 6
                let smallFont = NSFont.systemFont(ofSize: 10, weight: .semibold)
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: smallFont,
                    .foregroundColor: NSColor.black.withAlphaComponent(0.65)
                ]
                let overflowStr = overflowLabel as NSString
                let oSize = overflowStr.size(withAttributes: attrs)
                overflowStr.draw(at: NSPoint(x: x, y: floor((rect.height - oSize.height) / 2) + 0.5), withAttributes: attrs)
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    private func renderTemplateImage(segments: [MenuBarSegment], totalRequestedCount: Int) -> NSImage {
        Self.renderTemplateImage(segments: segments, totalRequestedCount: totalRequestedCount)
    }

    private func buildTooltip(preferences: MenuBarMonitorPreferences, snapshot: HardwareSnapshot?) -> String {
        var lines = ["OneMac System Monitor"]
        for item in preferences.enabledMetrics {
            let summary = MenuBarMetricFormatter.liveValueSummary(for: item, snapshot: snapshot)
            lines.append("\(item.displayName): \(summary.text)")
        }
        return lines.joined(separator: "\n")
    }
}
