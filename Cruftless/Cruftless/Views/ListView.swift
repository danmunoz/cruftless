import AppKit
import CruftlessCore
#if DEBUG
    import CruftlessFixtures
#endif
import SwiftUI

/// Root screen of the popover: capacity header, the tracked locations, footer.
public struct ListView: View {
    @Bindable public var model: AppModel
    public let onOpenSettings: () -> Void

    @State private var showsSizingNote = false
    @State private var copiedLocationId: String?
    @State private var copiedResetTask: Task<Void, Never>?

    public init(model: AppModel, onOpenSettings: @escaping () -> Void) {
        self.model = model
        self.onOpenSettings = onOpenSettings
    }

    public var body: some View {
        VStack(spacing: 0) {
            header
            Hairline()
            body(for: model.inventory)
            footer
        }
    }

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                // The running total is shown only when there is no inventory to show instead: a first ever scan, climbing from nothing.
                if let hero = heroBytes {
                    Text("about")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)

                    Text(ByteFormatter.format(hero))
                        .font(.system(size: 28, weight: .semibold))
                        .tracking(-0.5)
                        .monospacedDigit()
                        .contentTransition(.numericText())

                    Text("cleanable")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)

                    Button {
                        showsSizingNote.toggle()
                    } label: {
                        Image(systemName: showsSizingNote ? "info.circle.fill" : "info.circle")
                            .font(.system(size: 11))
                            .foregroundStyle(showsSizingNote ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.tertiary))
                            .contentShape(.circle)
                    }
                    .buttonStyle(.plain)
                    .help("How these sizes are measured")
                    .accessibilityLabel("How these sizes are measured")
                } else {
                    Text("Cruftless")
                        .font(.system(size: 20, weight: .semibold))
                }

                Spacer(minLength: 8)

                refreshControl
            }
            .animation(.snappy, value: heroBytes)

            if showsSizingNote, heroBytes != nil {
                Text(
                    "Approximate. Each row is what clearing that location would free: allocated space, with "
                        + "hardlinks and clones inside the location counted once. Compressed clones count once per "
                        + "copy and clones shared with another location are left out, so the space freed can differ either way."
                )
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            if let inventory = model.inventory {
                CapacityBarView(
                    capacity: inventory.capacity,
                    cleanableBytes: inventory.cleanableBytes
                )
            }
        }
        .padding(.top, 14)
        .padding(.horizontal, PopoverMetrics.bandInset)
        .padding(.bottom, 10)
        .animation(.snappy(duration: 0.2), value: showsSizingNote)
    }

    @ViewBuilder
    private var refreshControl: some View {
        if model.isScanning {
            ProgressView()
                .controlSize(.small)
                .frame(width: 20, height: 20)
                .help(scanningLabel ?? "Scanning…")
        } else {
            RefreshGlyphButton { model.refreshScan() }
        }
    }

    // MARK: - Body

    @ViewBuilder
    private func body(for inventory: Inventory?) -> some View {
        if let inventory, !inventory.entries.isEmpty {
            // A rescan keeps the rows it already has.
            entryList(inventory)
        } else if model.isScanning {
            scanningBody
        } else if let failure = model.scanFailure, inventory == nil {
            PopoverPlaceholder(
                symbol: "exclamationmark.triangle",
                title: "Scan failed",
                message: failure
            ) {
                Button("Try Again") { model.refreshScan() }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
            }
        } else if inventory == nil {
            PopoverPlaceholder(
                symbol: "internaldrive",
                title: "Nothing scanned yet",
                message: "Nothing is deleted without your review."
            ) {
                Button("Scan") { model.refreshScan() }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
            }
        } else {
            PopoverPlaceholder(
                symbol: "checkmark.circle",
                title: "Nothing to reclaim",
                message: "No tracked location is holding recoverable space."
            )
        }
    }

    /// The number the hero shows: the finished total when there is one, and the running total of a first ever scan otherwise.
    private var heroBytes: Int64? {
        if let inventory = model.inventory {
            return inventory.cleanableBytes
        }
        guard model.isScanning, model.scanProgress.hasPlan, !model.scanProgress.rows.isEmpty else {
            return nil
        }
        return model.scanProgress.cleanableBytes
    }

    /// "Scanning 6 of 13…" while a full scan the user asked for is running, nil otherwise.
    private var scanningLabel: String? {
        let progress = model.scanProgress
        guard model.isScanning, progress.hasPlan else { return nil }
        return "Scanning \(progress.completedCount) of \(progress.plannedCount)…"
    }

    /// The locations being measured at this instant.
    private var measuringIds: Set<String> {
        model.isScanning ? model.scanProgress.measuring : []
    }

    private func entryList(_ inventory: Inventory) -> some View {
        let measuring = measuringIds
        let visiblePlatforms = model.settings.platformSectionOrder.orderedPlatforms.filter { platform in
            inventory.entries.contains { $0.location.platform == platform }
        }
        return ScrollViewReader { proxy in
            entryScroll(inventory, measuring: measuring, visiblePlatforms: visiblePlatforms)
                .onChange(of: model.planFailure) { _, new in
                    if new != nil { scrollToNotices(proxy) }
                }
                .onChange(of: model.scanFailure) { _, new in
                    if new != nil { scrollToNotices(proxy) }
                }
                .onChange(of: model.preferenceIssues.count) { old, new in
                    if new > old { scrollToNotices(proxy) }
                }
        }
    }

    private func scrollToNotices(_ proxy: ScrollViewProxy) {
        withAnimation(.snappy) { proxy.scrollTo(Self.noticesId, anchor: .top) }
    }

    private static let noticesId = "list-notices"

    private func entryScroll(
        _ inventory: Inventory,
        measuring: Set<String>,
        visiblePlatforms: [DevelopmentPlatform]
    ) -> some View {
        ScrollView {
            LazyVStack(spacing: 2) {
                VStack(spacing: 0) {
                    if model.showsFirstContactStrip(on: .list) {
                        firstContactNotice
                    }

                    ForEach(model.preferenceIssues, id: \.self) { issue in
                        NoticeStrip(symbol: "gearshape.fill", tint: .orange, text: issue.message)
                    }

                    if let failure = model.scanFailure {
                        NoticeStrip(symbol: "exclamationmark.circle.fill", tint: .red, text: failure)
                    }

                    if let planFailure = model.planFailure {
                        NoticeStrip(symbol: "hand.raised.fill", tint: .red, text: planFailure)
                    }
                }
                .id(Self.noticesId)

                ForEach(visiblePlatforms, id: \.self) { platform in
                    PlatformInventorySection(
                        platform: platform,
                        entries: inventory.entries.filter { $0.location.platform == platform },
                        measuring: measuring,
                        preparingLocationId: model.preparingLocationId,
                        planningLocationId: model.planningLocationId,
                        copiedLocationId: copiedLocationId,
                        showsTopSeparator: platform != visiblePlatforms.first,
                        onSelect: { select($0) },
                        onAction: { performAction(for: $0) },
                        onRescan: { model.rescan(locationIds: [$0]) }
                    )
                }
            }
            .padding(.horizontal, 6)
            .padding(.top, 4)
            .padding(.bottom, 8)
            .animation(.snappy(duration: 0.2), value: measuring)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private var footer: some View {
        ListFooter(
            scanningLabel: scanningLabel,
            scannedAt: model.inventory?.scannedAt,
            isAutomaticScanPaused: model.isAutomaticScanPaused,
            runningAppsLabel: model.runningAppsFooterLabel,
            runningAppsWarning: model.runningAppsWarning,
            onOpenSettings: onOpenSettings
        )
    }

    // MARK: - Actions

    private func select(_ entry: InventoryEntry) {
        guard !entry.isUnavailable else { return }
        model.openDetail(for: entry.location)
    }

    private func performAction(for entry: InventoryEntry) {
        switch entry.location.tier {
        case .reveal:
            if let appURL = entry.rootURLs.first {
                NSWorkspace.shared.activateFileViewerSelecting([appURL])
            }
        case .info:
            guard entry.location.id == LocationCatalog.simulatorDyldCache.id else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(DesignTokens.dyldCacheCommand, forType: .string)
            confirmCopy(of: entry.location.id)
        case .irreversible:
            if entry.location.hasDrillDown {
                model.openDetail(for: entry.location)
            } else {
                Task { await model.planWholeLocation(entry) }
            }
        case .regen, .judgment:
            guard !model.isRestored(entry) else {
                model.refuseActionOnRestoredInventory()
                return
            }
            Task { await model.planWholeLocation(entry) }
        }
    }
}

private extension ListView {
    var scanningBody: some View {
        VStack(spacing: 0) {
            firstContactStrip(on: .scanning)
            if model.scanProgress.hasPlan {
                ScanningChecklistView(
                    progress: model.scanProgress,
                    onSelect: select,
                    onAction: { performAction(for: $0) }
                )
            } else {
                // Before the scan has said what it will cover there is no checklist to draw: a handful of frames, usually.
                PopoverPlaceholder(symbol: "magnifyingglass", title: "Scanning…", message: nil)
            }
        }
    }

    var firstContactNotice: some View {
        NoticeStrip(
            symbol: "checkmark.shield.fill",
            tint: .accentColor,
            text: FirstContactStrip.message,
            onDismiss: { withAnimation(.snappy(duration: 0.2)) { model.dismissFirstContactStrip() } }
        )
    }

    /// The strip above a screen that has no notice stack of its own.
    @ViewBuilder
    func firstContactStrip(on screen: PopoverListScreen) -> some View {
        if model.showsFirstContactStrip(on: screen) {
            firstContactNotice
                .padding(.horizontal, 6)
                .padding(.top, 4)
        }
    }

    func confirmCopy(of locationId: String) {
        copiedResetTask?.cancel()
        copiedLocationId = locationId
        copiedResetTask = Task {
            try? await Task.sleep(for: .milliseconds(1500))
            guard !Task.isCancelled else { return }
            copiedLocationId = nil
        }
    }
}
