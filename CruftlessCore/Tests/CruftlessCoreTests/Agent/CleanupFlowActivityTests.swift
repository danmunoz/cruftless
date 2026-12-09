import CruftlessCore
import Testing

@Suite("Open cleanup flow")
struct CleanupFlowActivityTests {
    private func isOpen(
        selecting: String? = nil,
        path: [CleanupFlowScreen] = [],
        sessions: [CleanupSessionStep] = [],
        preparing: Bool = false
    ) -> Bool {
        CleanupFlowActivity.isOpen(
            selectingLocationId: selecting,
            path: path,
            sessionSteps: sessions,
            isPreparingWholeLocationPlan: preparing
        )
    }

    @Test("Nothing open, a plain Detail, or a finished result is not a flow")
    func idle() {
        #expect(!isOpen())
        #expect(!isOpen(path: [.detail(locationId: "derivedData")]))
        #expect(!isOpen(path: [.detail(locationId: "derivedData"), .result], sessions: [.result, .selection]))
    }

    @Test("Selection mode counts only while its Detail is on the path")
    func selectionMode() {
        #expect(isOpen(selecting: "derivedData", path: [.detail(locationId: "derivedData")]))
        #expect(!isOpen(selecting: "derivedData"))
        #expect(!isOpen(selecting: "derivedData", path: [.detail(locationId: "archives")]))
    }

    @Test("Review, risk steps, Android tools, a session mid-review and a plan being prepared are flows")
    func openSteps() {
        #expect(isOpen(path: [.review]))
        #expect(isOpen(path: [.detail(locationId: "gradleCaches"), .riskReview]))
        #expect(isOpen(path: [.androidTools]))
        #expect(isOpen(sessions: [.riskReview]))
        #expect(isOpen(sessions: [.review]))
        #expect(isOpen(sessions: [.executing]))
        #expect(isOpen(preparing: true))
    }
}
