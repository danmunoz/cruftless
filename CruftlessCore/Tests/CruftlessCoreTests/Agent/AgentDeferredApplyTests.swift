import CruftlessCore
import Foundation
import Testing

@Suite("A deferred agent request resuming when its scan lands")
struct AgentDeferredApplyTests {
    private enum Screen: Equatable {
        case detail(String)
        case review
    }

    private let deferred = AgentDeferredApply<Screen>(requestID: UUID(), locationId: "derivedData", pathAtClick: [.detail("archives")])

    private func resumption(
        landed: Set<String> = ["derivedData"],
        isStaged: Bool = true,
        isPopoverShown: Bool = true,
        path: [Screen] = [.detail("archives")]
    ) -> AgentDeferredApply<Screen>.Resumption {
        deferred.resumption(landedLocationIDs: landed, isStaged: isStaged, isPopoverShown: isPopoverShown, currentPath: path)
    }

    @Test("It resumes when the scan covers its location, the popover is shown and the user is where they clicked")
    func resumes() {
        #expect(resumption() == .resume)
    }

    @Test("A scan of other locations keeps it waiting")
    func waits() {
        #expect(resumption(landed: ["archives"]) == .wait)
        #expect(resumption(landed: []) == .wait)
    }

    @Test("A closed popover or any navigation since the click drops it, so nothing opens unprompted")
    func dropsWhenTheUserMovedOn() {
        #expect(resumption(isPopoverShown: false) == .drop)
        #expect(resumption(path: []) == .drop)
        #expect(resumption(path: [.detail("archives"), .review]) == .drop)
        #expect(resumption(path: [.detail("derivedData")]) == .drop)
    }

    @Test("A request that is no longer staged is dropped whatever landed")
    func dropsResolvedRequest() {
        #expect(resumption(isStaged: false) == .drop)
        #expect(resumption(landed: [], isStaged: false) == .drop)
    }
}
