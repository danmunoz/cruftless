import CruftlessCore
import Foundation
import Testing

@Suite("One space-settle wait per plan")
struct PlanSpaceSettleTests {
    private static let baseline: Int64 = 100_000_000_000
    private static let deviceBytes: Int64 = 23_000_000_000
    private static let privateBytes: Int64 = 100_000_000
    private static let locationFreeable: Int64 = 40_000_000_000

    private static func devices(_ count: Int) -> [DeletionTarget] {
        (1 ... count).map { index in
            .simulatorDelete(
                udid: "DEVICE-\(index)",
                name: "iPhone 17 Pro test \(index)",
                isBooted: false,
                consequence: "",
                reclaimableBytes: deviceBytes
            )
        }
    }

    /// Twelve test simulators cloned from one another, as the scan measured them.
    private static func clonedLocation(_ targets: [DeletionTarget], extraAllocated: Int64 = 0) -> SpaceSettleExpectation {
        SpaceSettleExpectation(
            exclusiveBytesByTargetID: Dictionary(uniqueKeysWithValues: targets.map { ($0.id, privateBytes) }),
            location: .init(
                allocatedBytes: Int64(targets.count) * deviceBytes + extraAllocated,
                freeableBytes: locationFreeable
            )
        )
    }

    @Test("Deleting every clone waits once, for the location's freeable size")
    func clonesWaitOnceForFreeable() async {
        let targets = Self.devices(12)
        let capacity = ScriptedCapacity([Self.baseline, Self.baseline + Self.locationFreeable])
        let sleeps = SleepCounter()
        let recorder = ProgressRecorder()
        let executor = DeletionExecutor.testExecutor(
            simulatorExecutor: MockSimulatorExecutor(),
            capacitySampler: { capacity.next() },
            settleSleep: { try await sleeps.tick() }
        )

        let result = await executor.execute(.batch(targets), settleExpectation: Self.clonedLocation(targets)) {
            recorder.record($0)
        }

        #expect(result.allSucceeded)
        #expect(result.spaceSettle == .settled)
        #expect(recorder.values.filter { $0.phase == .waitingForSpace } == [
            DeletionProgress(verb: .delete, targetName: "iPhone 17 Pro test 12", phase: .waitingForSpace)
        ])
        // One baseline, then one quiet window: never a wait per device.
        #expect(capacity.samplesTaken == 1 + SpaceSettleDetector.quietWindowSamples + 1)
        #expect(sleeps.count == SpaceSettleDetector.quietWindowSamples)
    }

    @Test("The expected figure is what the location can return, not the devices' allocated sum")
    func expectedFigureIsArrivable() {
        let targets = Self.devices(12)
        let expectation = Self.clonedLocation(targets)

        #expect(expectation.expectedBytes(for: targets) == Self.locationFreeable)
        #expect(expectation.expectedBytes(for: targets) < targets.reduce(0) { $0 + $1.reclaimableBytes })
    }

    @Test("A subset expects the floor: freeable minus everything it leaves behind, or the targets' own bytes")
    func subsetExpectsFloor() {
        let targets = Self.devices(12)
        let expectation = Self.clonedLocation(targets)

        let eleven = Array(targets.prefix(11))
        #expect(expectation.expectedBytes(for: eleven) == Self.locationFreeable - Self.deviceBytes)

        let two = Array(targets.prefix(2))
        #expect(expectation.expectedBytes(for: two) == 2 * Self.privateBytes)
    }

    @Test("Bytes outside the devices lower the floor rather than inflate it")
    func otherBytesLowerFloor() {
        let targets = Self.devices(12)
        let expectation = Self.clonedLocation(targets, extraAllocated: 5_000_000_000)

        #expect(expectation.expectedBytes(for: targets) == Self.locationFreeable - 5_000_000_000)
    }

    @Test("An erase leaves the device folder behind, so its residue never counts as arriving")
    func eraseResidueIsSubtracted() {
        let erase = DeletionTarget.simulatorErase(
            udid: "ERASE-1", name: "iPhone", isBooted: false, consequence: "", reclaimableBytes: 4_000_000_000
        )
        let expectation = SpaceSettleExpectation(exclusiveBytesByTargetID: [erase.id: 4_000_000_000])

        #expect(expectation.expectedBytes(for: [erase]) == 4_000_000_000 - 64_000_000)
    }

    @Test("A runtime expects its reported size; an unmeasured device expects nothing")
    func runtimeAndUnmeasuredDevice() {
        let runtime = DeletionTarget.runtimeDelete(
            identifier: "com.apple.CoreSimulator.SimRuntime.iOS-17-4", name: "iOS 17.4", consequence: "",
            reclaimableBytes: 7_800_000_000
        )
        let device = Self.devices(1)[0]

        #expect(SpaceSettleExpectation.unmeasured.expectedBytes(for: [runtime, device]) == 7_800_000_000)
    }

    @Test("Never more than the succeeded targets hold, even with a stale location measurement")
    func neverMoreThanHeld() {
        let targets = Self.devices(2)
        let stale = SpaceSettleExpectation(
            exclusiveBytesByTargetID: [targets[0].id: 90_000_000_000],
            location: .init(allocatedBytes: 2 * Self.deviceBytes, freeableBytes: 2 * Self.deviceBytes)
        )

        #expect(stale.expectedBytes(for: targets) == 2 * Self.deviceBytes)
        #expect(stale.expectedBytes(for: [targets[0]]) == Self.deviceBytes)
    }

    @Test("A stopped batch still waits once, for the devices that did come off")
    func stoppedBatchSettlesAfterLoop() async {
        let targets = Self.devices(3)
        let capacity = ScriptedCapacity([Self.baseline, Self.baseline + Self.privateBytes])
        let recorder = ProgressRecorder()
        let stop = DeletionStopRequest()
        let executor = DeletionExecutor.testExecutor(
            simulatorExecutor: MockSimulatorExecutor(),
            capacitySampler: { capacity.next() }
        )

        let result = await executor.execute(
            .batch(targets),
            settleExpectation: Self.clonedLocation(targets),
            stopRequest: stop,
            onProgress: { recorder.record($0) },
            onItemEvent: { event in
                if case .started = event { stop.request() }
            }
        )

        #expect(result.succeededCount == 1)
        #expect(result.notAttemptedCount == 2)
        #expect(result.spaceSettle == .settled)
        #expect(recorder.values.filter { $0.phase == .waitingForSpace }.map(\.targetName) == ["iPhone 17 Pro test 1"])
    }

    @Test("A plan with no simctl target success reports no settle")
    func noSuccessNoSettle() async {
        var mock = MockSimulatorExecutor()
        mock.shouldFailDelete = true
        let capacity = ScriptedCapacity([Self.baseline])
        let executor = DeletionExecutor.testExecutor(simulatorExecutor: mock, capacitySampler: { capacity.next() })

        let result = await executor.execute(.batch(Self.devices(2)))

        #expect(result.failedCount == 2)
        #expect(result.spaceSettle == nil)
        #expect(capacity.samplesTaken == 1)
    }
}
