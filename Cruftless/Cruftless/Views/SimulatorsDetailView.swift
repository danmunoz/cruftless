import CruftlessCore
import SwiftUI

/// Drill-down for CoreSimulator devices.
public struct SimulatorsDetailView: View {
    public let location: TrackedLocation
    @Bindable public var model: AppModel
    public let backTitle: String

    @State private var expanded: Set<String> = []
    @State private var bloat: [String: [BloatSubPath]] = [:]

    @State private var pinned: DrillDownContent?
    @State private var pinnedSharing: CloneSharing?

    public init(location: TrackedLocation, model: AppModel, backTitle: String = "Overview") {
        self.location = location
        self.model = model
        self.backTitle = backTitle
        _pinned = State(initialValue: model.drillDowns[location.id])
        _pinnedSharing = State(initialValue: model.cloneSharing[location.id])
    }

    private var contents: DrillDownContent? {
        model.isNavigating ? pinned : model.drillDowns[location.id]
    }

    /// The clone table that came with `contents`, pinned the same way.
    private var sharing: CloneSharing? {
        model.isNavigating ? pinnedSharing : model.cloneSharing[location.id]
    }

    private var devices: [SimDevice] {
        contents?.devices?.devices ?? []
    }

    /// A device directory is named for its UDID, so the scan's per-child breakdown is already a per-device size table.
    private var sizes: [String: ItemSize] {
        contents?.devices?.sizes ?? [:]
    }

    #if DEBUG
        /// Preview-only seam for this screen's *own* state: which devices are expanded and what their known-bloat listing holds.
        init(
            location: TrackedLocation,
            model: AppModel,
            backTitle: String = "Overview",
            previewBloat: [String: [BloatSubPath]] = [:],
            previewExpanded: Set<String> = []
        ) {
            self.location = location
            self.model = model
            self.backTitle = backTitle
            _bloat = State(initialValue: previewBloat)
            _expanded = State(initialValue: previewExpanded)
            _pinned = State(initialValue: model.drillDowns[location.id])
        _pinnedSharing = State(initialValue: model.cloneSharing[location.id])
        }
    #endif

    private var unavailable: [SimDevice] {
        devices.filter(\.runtimeAvailability.isConfirmedMissing)
    }

    private var available: [SimDevice] {
        devices.filter { !$0.runtimeAvailability.isConfirmedMissing }
    }

    public var body: some View {
        LocationDetailScaffold(location: location, model: model, backTitle: backTitle, summary: detailSummary) {
            LoadStateView(
                isLoading: contents == nil,
                loadingTitle: "Reading simulators…",
                error: contents?.failureReason,
                errorTitle: "Couldn't read simulators",
                isEmpty: devices.isEmpty,
                emptySymbol: "iphone.slash",
                emptyTitle: "No simulators",
                emptyMessage: "CoreSimulator has no devices on this Mac.",
                retry: { model.reloadDrillDown(for: location) },
                content: { content }
            )
        } footerTrailing: {
            if bootedCount > 0 {
                Text("\(bootedCount) booted")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
    }

    private var content: some View {
        LazyVStack(spacing: 2) {
            if let planFailure = model.planFailure {
                NoticeStrip(symbol: "hand.raised.fill", tint: .red, text: planFailure)
            }

            if !unavailable.isEmpty {
                runtimeRemovedHeader
                ForEach(unavailable) { unavailableRow($0) }
            }

            ForEach(runtimeSections, id: \.runtimeId) { section in
                PopoverSectionHeader(
                    title: Naming.runtime(identifier: section.runtimeId),
                    subtitle: Text(
                        "^[\(section.devices.count) device](inflect: true) · \(ByteFormatter.format(section.total))"
                    )
                )
                ForEach(section.devices) { device in
                    deviceRow(device)
                    if expanded.contains(device.id), device.deviceSet.kind == .ordinary {
                        bloatGroup(for: device)
                    }
                }
            }

            DetailRemainderRows(breakdown: sizeBreakdown)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 8)
    }

    private var runtimeRemovedHeader: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("Runtime removed")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(DesignTokens.tierColor(for: .irreversible))

            Spacer(minLength: 8)

            Text(ByteFormatter.format(total(of: unavailable)))
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .monospacedDigit()
        }
        .padding(.horizontal, PopoverMetrics.rowInset)
        .padding(.top, 10)
        .padding(.bottom, 2)
    }

    private func unavailableRow(_ device: SimDevice) -> some View {
        PopoverRow(
            icon: .symbol("exclamationmark.triangle"),
            title: device.name,
            sizeBytes: sizeBytes(for: device),
            action: device.mutationIssue == nil && (device.deviceSet.kind == .ordinary || device.state.isShutdown)
                ? RowAction(
                    device.deviceSet.kind == .xctest ? "Delete" : DesignTokens.actionLabel(for: .irreversible),
                    isDestructive: true,
                    accessibilityLabel: device.deviceSet.kind == .xctest ? "Delete Test Simulator" : nil
                ) { plan(.delete, for: device) }
                : nil,
            reveal: device.deviceDirectory,
            allowsTallCaption: true
        ) {
            deviceStatusCaption(device, status: "Can't boot")
        }
    }

    private func deviceRow(_ device: SimDevice) -> some View {
        let canExpand = device.deviceSet.kind == .ordinary
        return PopoverRow(
            icon: .symbol(canExpand ? (expanded.contains(device.id) ? "chevron.down" : "chevron.right") : "iphone"),
            title: device.name,
            sizeBytes: sizeBytes(for: device),
            action: device.deviceSet.kind == .xctest
                ? (device.state.isShutdown && device.mutationIssue == nil ? RowAction(
                    "Delete", isDestructive: true, accessibilityLabel: "Delete Test Simulator"
                ) { plan(
                    .delete,
                    for: device
                ) } : nil)
                : eraseAction(for: device),
            reveal: device.deviceDirectory,
            allowsTallCaption: true,
            onSelect: canExpand ? { toggle(device) } : nil,
            caption: { deviceCaption(device) }
        )
    }

    /// Booted shows a green dot.
    private func deviceCaption(_ device: SimDevice) -> some View {
        deviceStatusCaption(device)
    }

    private func eraseAction(for device: SimDevice) -> RowAction? {
        guard device.mutationIssue == nil else { return nil }
        return RowAction(device.state.isBooted ? "Shut Down and Erase" : "Erase") {
            plan(.erase, for: device)
        }
    }

    private func deviceStatusCaption(_ device: SimDevice, status: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text(Naming.runtime(identifier: device.runtime))
                    .foregroundStyle(.secondary)
                if device.deviceSet.kind == .xctest {
                    Text(verbatim: "· \(device.udid.suffix(6))")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: true, vertical: false)
                }
                if let status {
                    Text(verbatim: "·")
                        .foregroundStyle(.tertiary)
                    Text(status)
                        .foregroundStyle(.secondary)
                } else if device.state.isBooted {
                    Text(verbatim: "·")
                        .foregroundStyle(.tertiary)
                    Text("Booted")
                        .foregroundStyle(.secondary)
                }
            }
            AllocatedSizeCaptionText(size: sizes[device.udid] ?? .zero)
            if let mutationIssue = device.mutationIssue {
                Text(mutationIssue)
                    .foregroundStyle(.orange)
                    .lineLimit(nil)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if case let .installedUnavailable(reason) = device.runtimeAvailability {
                Text("Runtime installed but unavailable · \(reason)")
                    .foregroundStyle(.orange)
                    .lineLimit(nil)
                    .fixedSize(horizontal: false, vertical: true)
            } else if case let .unknown(reason) = device.runtimeAvailability {
                Text("Runtime status unknown · \(reason)")
                    .foregroundStyle(.orange)
                    .lineLimit(nil)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private func bloatGroup(for device: SimDevice) -> some View {
        let paths = bloat[device.udid] ?? []
        let total = paths.reduce(0) { $0 + $1.freeableBytes }

        VStack(alignment: .leading, spacing: 6) {
            if paths.isEmpty {
                Text("Nothing cleanable inside this device.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else {
                Text("Cleanable inside this device · \(ByteFormatter.format(total))")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)

                ForEach(paths) { path in
                    HStack {
                        Text(path.title)
                            .font(.system(size: 12))
                        Spacer(minLength: 8)
                        Text(ByteFormatter.format(path.freeableBytes))
                            .font(.system(size: 12))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }

                HStack {
                    Spacer()
                    Button("Clear") { plan(.bloat, for: device) }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                        .disabled(!device.state.isShutdown)
                        .help(device.state.isShutdown ? "" : "Shut the simulator down first.")
                }
            }
        }
        .padding(10)
        .glassEffect(in: .rect(cornerRadius: 12))
        .padding(.leading, 30)
        .padding(.trailing, 6)
        .padding(.vertical, 2)
        .task(id: device.udid) {
            await loadBloatIfNeeded(for: device)
        }
    }
}

private struct RuntimeSection {
    let runtimeId: String
    let devices: [SimDevice]
    let total: Int64
}

private enum SimulatorDeviceAction { case erase, delete, bloat }

// MARK: - Grouping and totals

private extension SimulatorsDetailView {
    /// The row's freeable size, split into the devices, what they share and what none of them holds.
    var sizeBreakdown: DetailSizeBreakdown {
        let entry = model.inventory?.entries.first { $0.id == location.id }
        let rowBytes = entry.flatMap { $0.isUnavailable || model.isRestored($0) ? nil : $0.freeableBytes }
        let items = devices.map { sizes[$0.udid] ?? .zero }
        let listed = sharing?.freeableBytes(of: CloneSharing.items(zip(devices, items).map { ($0.deviceDirectory, $1.freeableBytes) }))
        return DetailSizeBreakdown(items: items, locationFreeableBytes: rowBytes, listedFreeable: listed)
    }

    var runtimeSections: [RuntimeSection] {
        Dictionary(grouping: available, by: \.runtime)
            .map { runtimeId, devices in
                RuntimeSection(runtimeId: runtimeId, devices: devices, total: total(of: devices))
            }
            .sorted { $0.total > $1.total }
    }

    var detailSummary: DetailSummary? {
        guard let contents, !contents.isUnavailable else { return nil }
        return DetailSummary(bytes: sizeBreakdown.totalBytes, count: devices.count, unit: .device)
    }

    var bootedCount: Int {
        devices.count { $0.state.isBooted }
    }

    func total(of group: [SimDevice]) -> Int64 {
        group.reduce(0) { $0 + (sizes[$1.udid]?.freeableBytes ?? 0) }
    }

    func sizeBytes(for device: SimDevice) -> Int64? {
        sizes[device.udid]?.freeableBytes
    }
}

// MARK: - Behaviour

private extension SimulatorsDetailView {
    func toggle(_ device: SimDevice) {
        guard device.deviceSet.kind == .ordinary else { return }
        if expanded.contains(device.id) {
            expanded.remove(device.id)
        } else {
            expanded.insert(device.id)
        }
    }

    /// Loads `knownBloat` for one device into the cache, unless it is already cached.
    func loadBloatIfNeeded(for device: SimDevice) async {
        guard bloat[device.udid] == nil else { return }
        let service = model.simulatorService
        let result = await Self.knownBloat(service: service, device: device)
        guard !Task.isCancelled else { return }
        bloat[device.udid] = result
    }

    nonisolated static func knownBloat(service: SimulatorService, device: SimDevice) async -> [BloatSubPath] {
        service.knownBloat(for: device)
    }

    /// Planning refusals are shown, not swallowed.
    func plan(_ action: SimulatorDeviceAction, for device: SimDevice) {
        let size = sizes[device.udid] ?? .zero
        model.plan { context in
            let plan: DeletionPlan = switch action {
            case .erase: try DeletionPlanner.simulatorErase(for: device, size: size, context: context)
            case .delete: try DeletionPlanner.simulatorDevices([(device: device, size: size)], context: context)
            case .bloat: try DeletionPlanner.simulatorBloat(for: device, context: context)
            }
            guard !plan.isEmpty else {
                throw DeletionPlanningError.nothingToPlan(title: device.name)
            }
            return plan
        }
    }
}
