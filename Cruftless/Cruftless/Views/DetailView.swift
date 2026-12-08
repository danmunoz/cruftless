import AppKit
import CruftlessCore
import SwiftUI

public struct DetailView: View {
    public let location: TrackedLocation
    @Bindable public var model: AppModel
    public let backTitle: String

    /// What this screen was pushed with, held for as long as the slide lasts.
    @State private var pinned: DrillDownContent?
    @State private var pinnedSharing: CloneSharing?

    public init(location: TrackedLocation, model: AppModel, backTitle: String = "Overview") {
        self.location = location
        self.model = model
        self.backTitle = backTitle
        _pinned = State(initialValue: model.drillDowns[location.id])
        _pinnedSharing = State(initialValue: model.cloneSharing[location.id])
    }

    /// Pinned while navigating, live once the push has settled.
    private var contents: DrillDownContent? {
        model.isNavigating ? pinned : model.drillDowns[location.id]
    }

    /// The clone table that came with `contents`, pinned the same way.
    private var sharing: CloneSharing? {
        model.isNavigating ? pinnedSharing : model.cloneSharing[location.id]
    }

    private var children: [ChildEntry] {
        contents?.children ?? []
    }

    /// Roots the access gate kept the scan out of, listed read-only after the measured rows.
    private var blockedRoots: [BlockedAccess] {
        model.inventory?.entries.first { $0.id == location.id }?.accessNeed?.blocked ?? []
    }

    /// The row's freeable size, split into the items, what they share and what none of them holds.
    private var sizeBreakdown: DetailSizeBreakdown {
        let entry = model.inventory?.entries.first { $0.id == location.id }
        let rowBytes = entry.flatMap { $0.isUnavailable || model.isRestored($0) ? nil : $0.freeableBytes }
        let listed = sharing?.freeableBytes(of: CloneSharing.items(children.map { ($0.url, $0.freeableBytes) }))
        return DetailSizeBreakdown(items: children.map(\.size), locationFreeableBytes: rowBytes, listedFreeable: listed)
    }

    private var batchableChildren: [ChildEntry] {
        children.filter { !$0.isFlagged }
    }

    private var hasRows: Bool {
        contents?.children.map { !$0.isEmpty } ?? false
    }

    private var detailSummary: DetailSummary? {
        guard let contents, !contents.isUnavailable else { return nil }
        return DetailSummary(bytes: sizeBreakdown.totalBytes, count: children.count, unit: .item)
    }

    private var offersClearAll: Bool {
        hasRows && !batchableChildren.isEmpty && location.tier.isDeletable && !location.mutationPolicy.isReadOnly
    }

    private var isDerivedData: Bool {
        location.id == LocationCatalog.derivedData.id
    }

    /// Derived Data folders whose project is gone, offered as one selection.
    private var orphanedProjects: OrphanedProjectsSuggestion? {
        guard isDerivedData, !location.mutationPolicy.isReadOnly else { return nil }
        return OrphanedProjectsSuggestion(children: children, protectedPaths: model.settings.protectedPathPolicy)
    }

    private var hasNotes: Bool {
        contents?.inventoryIssue != nil
            || !(contents?.androidSDKDiagnostics.isEmpty ?? true)
    }

    public var body: some View {
        LocationDetailScaffold(location: location, model: model, backTitle: backTitle, summary: detailSummary) {
            LoadStateView(
                isLoading: contents == nil,
                loadingTitle: "Reading \(location.title)…",
                error: contents?.failureReason,
                errorTitle: "Couldn't read \(location.title)",
                isEmpty: children.isEmpty && blockedRoots.isEmpty && (contents?.androidSDKDiagnostics.isEmpty ?? true),
                emptySymbol: "folder",
                emptyTitle: "Nothing here",
                emptyMessage: "This location has no items Cruftless can list.",
                retry: { model.reloadDrillDown(for: location) },
                content: { content }
            )
        } footerTrailing: {
            if offersClearAll {
                clearAllFooter
            } else if let route = entryRoute, !routeChildren.isEmpty {
                Button(route.footerLabel) { planEntries(routeChildren) }
                    .buttonStyle(.glass)
                    .controlSize(.large)
            }
        }
    }

    private var content: some View {
        LazyVStack(spacing: 2) {
            if hasNotes {
                notes
            }

            if let planFailure = model.planFailure {
                NoticeStrip(symbol: "hand.raised.fill", tint: .red, text: planFailure)
            }

            if let runningNotice {
                NoticeStrip(symbol: "exclamationmark.triangle.fill", tint: .orange, text: runningNotice)
            }

            if let orphanedProjects {
                OrphanedProjectsCard(suggestion: orphanedProjects, isDisabled: model.isDeleting) {
                    withAnimation(.snappy(duration: 0.2)) {
                        model.beginSelectionMode(for: location, preselecting: orphanedProjects.childIDs)
                    }
                }
                .padding(.bottom, 6)
            }

            ForEach(children) { child in
                childRow(child)
            }

            DetailRemainderRows(breakdown: sizeBreakdown)

            ForEach(blockedRoots, id: \.path) { blocked in
                BlockedAccessRow(blocked: blocked)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 8)
    }

    /// Location-level notices that belong above the rows: inventory issues and SDK diagnostics.
    private var notes: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let issue = contents?.inventoryIssue {
                Label(issue, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            ForEach(contents?.androidSDKDiagnostics ?? []) { diagnostic in
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(diagnostic.category.rawValue) · \(diagnostic.reason.message)")
                        .font(.system(size: 10, weight: .medium))
                    Text(diagnostic.relativePath)
                        .font(.system(size: 10, design: .monospaced))
                        .textSelection(.enabled)
                    Text(
                        "source.properties: \(diagnostic.sourcePropertiesStatus.rawValue) · " +
                            "package.xml: \(diagnostic.packageXMLStatus.rawValue)"
                    )
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(7)
                .background(.orange.opacity(0.08), in: .rect(cornerRadius: 6))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, PopoverMetrics.rowInset)
        .padding(.bottom, 6)
    }

    /// Why some rows here cannot be cleared right now: Studio is open, or a Gradle daemon holds its version.
    private var runningNotice: String? {
        guard let running = model.runningApps else { return nil }
        switch location.itemRemoval {
        case .androidStudioCaches where running.isAndroidStudioRunning:
            return "Android Studio is open. Quit it to clear its caches."
        case .gradleDownloads where !running.gradleDaemonVersions.isEmpty:
            let versions = running.gradleDaemonVersions.sorted().map { "Gradle \($0)" }
            let list = ListFormatter.localizedString(byJoining: versions)
            return "A daemon is running \(list). Its distribution and logs stay until it stops."
        default:
            return nil
        }
    }

    /// Studio caches, Gradle downloads and project build output: read-only locations with a narrow per-entry route.
    private var entryRoute: AndroidEntryRoute? {
        AndroidEntryRoute(location: location, protectedPaths: model.settings.protectedPathPolicy)
    }

    /// Every entry the route can clear; Local History, settings and Gradle bookkeeping never are.
    private var routeChildren: [ChildEntry] {
        guard let route = entryRoute else { return [] }
        return children.filter(route.isEligible)
    }

    private func planEntries(_ entries: [ChildEntry]) {
        guard let route = entryRoute else { return }
        model.plan { context in
            try route.plan(entries, context: context)
        }
    }

    private func childRow(_ child: ChildEntry) -> some View {
        let cacheRoots = location.id == LocationCatalog.gradleCaches.id ? location.resolveRoots() : []
        let isRiskEligibleGradleEntry = location.id == LocationCatalog.gradleCaches.id
            && GradleCacheEntryPolicy.isEligible(child, cacheRoots: cacheRoots)
        let route = entryRoute
        let isRouteEntry = route?.isEligible(child) ?? false
        return PopoverRow(
            icon: nil,
            title: route?.title(for: child) ?? displayName(for: child),
            titleTag: isDerivedData && child.isOrphanedProject ? .orphaned : nil,
            sizeBytes: child.freeableBytes,
            flagTint: child.isFlagged ? DesignTokens.tierColor(for: child.tier) : nil,
            action: isRouteEntry
                ? RowAction("Clear") { planEntries([child]) }
                : rowAction(for: child, gradleCacheRoots: cacheRoots),
            reveal: location.tier == .reveal ? nil : child.url,
            isReadOnly: location.mutationPolicy == .readOnly && !isRiskEligibleGradleEntry && !isAndroidDevice(child)
                && !isAndroidSDKPackage(child) && !isRouteEntry,
            allowsTallCaption: AllocatedSizeCaption.text(for: child.size) != nil
        ) {
            VStack(alignment: .leading, spacing: 1) {
                if isDerivedData {
                    DerivedDataWorkspaceCaption(workspace: child.workspace)
                } else if let caption = route?.caption(for: child, isEligible: isRouteEntry) {
                    Text(caption)
                        .foregroundStyle(.secondary)
                }
                AllocatedSizeCaptionText(size: child.size)
            }
        }
        .help(location.platform == .android ? child.url.path(percentEncoded: false) : child.name)
    }

    private func rowAction(for child: ChildEntry, gradleCacheRoots: [URL]) -> RowAction? {
        if isAndroidDevice(child) {
            return RowAction("Delete Device", isDestructive: true) { model.requestAndroidAVDDeletion(child) }
        }
        if isAndroidSDKPackage(child) {
            return RowAction("Remove", isDestructive: true) { model.requestAndroidSDKPackageRemoval(child) }
        }
        if location.id == LocationCatalog.gradleCaches.id {
            guard GradleCacheEntryPolicy.isEligible(child, cacheRoots: gradleCacheRoots) else {
                return nil
            }
            return RowAction("Clear") {
                model.openGradleCacheRiskWarning(for: child, in: location)
            }
        }
        guard !location.mutationPolicy.isReadOnly else { return nil }

        if location.tier == .reveal {
            return RowAction(DesignTokens.actionLabel(for: .reveal)) {
                NSWorkspace.shared.activateFileViewerSelecting([child.url])
            }
        } else {
            return RowAction(DesignTokens.actionLabel(for: child.tier), isDestructive: child.isFlagged) {
                model.plan { context in
                    try DeletionPlanner.child(child, in: location, context: context)
                }
            }
        }
    }

    private var clearAllFooter: some View {
        HStack(spacing: 10) {
            if batchableChildren.count < children.count {
                Text("Archives marked ⚠ are not included.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button("Clear All") {
                model.plan { context in
                    try DeletionPlanner.children(batchableChildren, in: location, context: context)
                }
            }
            .buttonStyle(.glass)
            .controlSize(.large)
        }
    }

}

// MARK: - Row identity

private extension DetailView {
    func isAndroidDevice(_ child: ChildEntry) -> Bool {
        location.id == LocationCatalog.androidAVDs.id && child.id != "androidAVDs-unclassified"
    }

    func isAndroidSDKPackage(_ child: ChildEntry) -> Bool {
        location.id == LocationCatalog.androidSDK.id && child.id != "androidSDK-unclassified"
    }

    func displayName(for child: ChildEntry) -> String {
        switch location.id {
        case LocationCatalog.deviceSupport.id:
            Naming.deviceSupportFolder(child.name)
        case LocationCatalog.derivedData.id:
            Naming.derivedDataFolder(child.name)
        default:
            child.name
        }
    }
}
