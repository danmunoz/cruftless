import CruftlessCore
import Foundation

/// The per-entry removal route of an Android location that is otherwise read-only: Studio caches, Gradle downloads,
/// or project build output.
struct AndroidEntryRoute {
    let location: TrackedLocation
    private let protectedPaths: ProtectedPaths
    private let gradleRoots: [URL]

    init?(location: TrackedLocation, protectedPaths: ProtectedPaths) {
        guard [.androidStudioCaches, .gradleDownloads, .projectBuildOutput].contains(location.itemRemoval) else { return nil }
        self.location = location
        self.protectedPaths = protectedPaths
        gradleRoots = location.itemRemoval == .gradleDownloads ? location.resolveRoots() : []
    }

    /// The button that plans every eligible entry at once.
    var footerLabel: String {
        location.itemRemoval == .androidStudioCaches ? "Clear Caches" : "Clear All"
    }

    func isEligible(_ child: ChildEntry) -> Bool {
        switch location.itemRemoval {
        case .androidStudioCaches: AndroidStudioCaches.isEligible(child, protectedPaths: protectedPaths)
        case .gradleDownloads: GradleDownloads.isEligible(child, roots: gradleRoots)
        case .projectBuildOutput: ProjectBuildOutput.isRecognized(child.url, folders: ProjectFoldersStore.shared.folders())
        default: false
        }
    }

    func title(for child: ChildEntry) -> String? {
        switch location.itemRemoval {
        case .androidStudioCaches:
            return AndroidStudioCaches.title(for: child.name)
        case .gradleDownloads:
            guard let kind = GradleDownloads.kind(of: child.url, roots: gradleRoots) else { return nil }
            return GradleDownloads.title(for: child.name, kind: kind)
        case .projectBuildOutput:
            return ProjectBuildOutput.title(for: child.url)
        default:
            return nil
        }
    }

    /// Studio's version for its entries, what a Gradle download is, and "kept" for anything the route leaves alone.
    func caption(for child: ChildEntry, isEligible: Bool) -> String? {
        switch location.itemRemoval {
        case .androidStudioCaches:
            guard let version = AndroidStudioCaches.versionTitle(for: child.url) else { return nil }
            return isEligible ? version : "\(version) · kept"
        case .gradleDownloads:
            guard let kind = GradleDownloads.kind(of: child.url, roots: gradleRoots) else { return nil }
            return GradleDownloads.caption(for: child.name, kind: kind)
        case .projectBuildOutput:
            guard let project = ProjectBuildOutput.projectName(for: child.url) else { return nil }
            guard let date = child.staleness.lastUsedDate else { return project }
            return "\(project) · \(date.formatted(.relative(presentation: .named)))"
        default:
            return nil
        }
    }

    func plan(_ entries: [ChildEntry], context: PlanningContext) throws -> DeletionPlan {
        switch location.itemRemoval {
        case .androidStudioCaches:
            try DeletionPlanner.androidStudioCaches(entries, in: location, context: context)
        case .gradleDownloads:
            try DeletionPlanner.gradleDownloads(entries, in: location, context: context, roots: gradleRoots)
        case .projectBuildOutput:
            try DeletionPlanner.projectBuildOutput(entries, in: location, context: context)
        default:
            throw DeletionPlanningError.readOnlyLocation(title: location.title)
        }
    }
}
