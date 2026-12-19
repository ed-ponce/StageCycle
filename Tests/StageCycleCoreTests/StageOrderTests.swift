import XCTest
@testable import StageCycleCore

final class StageOrderTests: XCTestCase {
    func testInitialOrderUsesSidebarThenActiveStage() {
        var order = StageOrder()
        order.reconcile(sidebarKeys: ["10,11", "20"], currentKey: "30,31")
        XCTAssertEqual(order.keys, ["10,11", "20", "30,31"])
    }

    func testNextAndPreviousWrapAround() {
        let order = StageOrder(savedKeys: ["A", "B", "C"])
        XCTAssertEqual(order.targetKey(from: "A", direction: .previous), "C")
        XCTAssertEqual(order.targetKey(from: "C", direction: .next), "A")
    }

    func testSingleStageTargetsItself() {
        let order = StageOrder(savedKeys: ["A"])
        XCTAssertEqual(order.targetKey(from: "A", direction: .next), "A")
        XCTAssertEqual(order.targetKey(from: "A", direction: .previous), "A")
    }

    func testOppositeDirectionsReturnToStartingStage() {
        let order = StageOrder(savedKeys: ["A", "B", "C"])
        let afterNext = order.targetKey(from: "B", direction: .next)
        XCTAssertEqual(afterNext, "C")
        XCTAssertEqual(order.targetKey(from: afterNext!, direction: .previous), "B")

        let afterPrevious = order.targetKey(from: "B", direction: .previous)
        XCTAssertEqual(afterPrevious, "A")
        XCTAssertEqual(order.targetKey(from: afterPrevious!, direction: .next), "B")
    }

    func testNewGroupsAreAppendedWithoutReorderingExistingGroups() {
        var order = StageOrder(savedKeys: ["A", "B", "C"])
        order.reconcile(sidebarKeys: ["C", "D", "B"], currentKey: "A")
        XCTAssertEqual(order.keys, ["A", "B", "C", "D"])
    }

    func testWindowMembershipChangesPreserveTheExistingSlot() {
        var order = StageOrder(savedKeys: ["10,11", "20", "30"])
        let remapped = order.reconcile(
            sidebarKeys: ["20", "10,11,12"],
            currentKey: "30"
        )
        XCTAssertEqual(remapped["10,11"], "10,11,12")
        XCTAssertEqual(order.keys, ["10,11,12", "20", "30"])
    }

    func testAmbiguousOverlapDoesNotChooseArbitrarily() {
        var order = StageOrder(savedKeys: ["10,20"])
        let remapped = order.reconcile(
            sidebarKeys: ["10,30", "20,40"],
            currentKey: "90"
        )
        XCTAssertNil(remapped["10,20"])
        XCTAssertEqual(Set(order.keys), Set(["10,30", "20,40", "90"]))
    }

    func testDuplicateAndEmptyKeysAreRemoved() {
        var order = StageOrder(savedKeys: ["A", "A", "", "B"])
        XCTAssertEqual(order.keys, ["A", "B"])
        order.reconcile(sidebarKeys: ["B", "C", "C"], currentKey: "A")
        XCTAssertEqual(order.keys, ["A", "B", "C"])
    }

    func testResetClearsTheSequence() {
        var order = StageOrder(savedKeys: ["A", "B"])
        order.reset()
        XCTAssertTrue(order.keys.isEmpty)
    }

    func testWindowIDKeyIsCanonicalAndDeduplicated() {
        XCTAssertEqual(StageOrder.key(forWindowIDs: [12, 4, 12, 8]), "4,8,12")
    }
}

final class StageCycleStateTests: XCTestCase {
    private func seededState() -> StageCycleState {
        var state = StageCycleState(savedKeys: ["A", "B", "C"])
        state.reconcile(
            sidebarKeys: ["B", "C"],
            actualCurrentKey: "A",
            observationRevision: state.revision
        )
        return state
    }

    func testRequestAdvancesLogicalCursorImmediately() {
        var state = seededState()
        let request = state.request(.next)

        XCTAssertEqual(request?.targetKey, "B")
        XCTAssertEqual(state.currentKey, "B")
        XCTAssertTrue(state.hasPendingActivation)
    }

    func testObservationStartedBeforeRequestCannotMoveCursorBackwards() {
        var state = seededState()
        let observationRevision = state.revision
        let request = state.request(.next)!

        state.reconcile(
            sidebarKeys: ["B", "C"],
            actualCurrentKey: "A",
            observationRevision: observationRevision
        )

        XCTAssertEqual(state.currentKey, "B")
        XCTAssertEqual(state.pendingGeneration, request.generation)
    }

    func testObservationDuringPendingActivationPreservesRequestedCursor() {
        var state = seededState()
        _ = state.request(.next)
        let observationRevision = state.revision

        state.reconcile(
            sidebarKeys: ["B", "C"],
            actualCurrentKey: "A",
            observationRevision: observationRevision
        )

        XCTAssertEqual(state.currentKey, "B")
        XCTAssertTrue(state.hasPendingActivation)
    }

    func testConfirmationSettlesPendingGeneration() {
        var state = seededState()
        let request = state.request(.next)!

        XCTAssertTrue(state.confirm(
            actualCurrentKey: "B",
            ifCurrentGeneration: request.generation
        ))
        XCTAssertEqual(state.currentKey, "B")
        XCTAssertFalse(state.hasPendingActivation)
    }

    func testFailedActivationResynchronizesToActualStage() {
        var state = seededState()
        let request = state.request(.next)!

        XCTAssertTrue(state.resynchronize(
            actualCurrentKey: "A",
            ifCurrentGeneration: request.generation
        ))
        XCTAssertEqual(state.currentKey, "A")
        XCTAssertFalse(state.hasPendingActivation)
    }

    func testStaleConfirmationCannotOverrideNewerRequest() {
        var state = seededState()
        let first = state.request(.next)!
        let second = state.request(.next)!

        XCTAssertFalse(state.confirm(
            actualCurrentKey: "B",
            ifCurrentGeneration: first.generation
        ))
        XCTAssertEqual(state.currentKey, "C")
        XCTAssertEqual(state.pendingGeneration, second.generation)
    }

    func testRepeatedConfirmationCannotSettleAnAlreadySettledRequest() {
        var state = seededState()
        let request = state.request(.next)!

        XCTAssertTrue(state.confirm(
            actualCurrentKey: "B",
            ifCurrentGeneration: request.generation
        ))
        XCTAssertFalse(state.confirm(
            actualCurrentKey: "A",
            ifCurrentGeneration: request.generation
        ))
        XCTAssertEqual(state.currentKey, "B")
    }

    func testStaleFailureCannotRollbackNewerRequest() {
        var state = seededState()
        let first = state.request(.next)!
        _ = state.request(.next)

        XCTAssertFalse(state.resynchronize(
            actualCurrentKey: "A",
            ifCurrentGeneration: first.generation
        ))
        XCTAssertEqual(state.currentKey, "C")
    }

    func testAmbiguousVerificationAbandonsCursorUntilNextObservation() {
        var state = seededState()
        let request = state.request(.next)!

        XCTAssertTrue(state.abandonPendingActivation(ifCurrentGeneration: request.generation))
        XCTAssertNil(state.currentKey)
        XCTAssertFalse(state.hasPendingActivation)

        state.reconcile(
            sidebarKeys: ["B", "C"],
            actualCurrentKey: "A",
            observationRevision: state.revision
        )
        XCTAssertEqual(state.currentKey, "A")
    }

    func testPendingCursorSurvivesWindowMembershipRemap() {
        var state = StageCycleState(savedKeys: ["10,11", "20", "30"], currentKey: "10,11")
        _ = state.request(.next)!

        state.reconcile(
            sidebarKeys: ["20,21", "30"],
            actualCurrentKey: "10,11",
            observationRevision: state.revision
        )

        XCTAssertEqual(state.order.keys, ["10,11", "20,21", "30"])
        XCTAssertEqual(state.currentKey, "20,21")
    }

    func testObservationStartedDuringPendingActivationCannotUndoLaterConfirmation() {
        var state = seededState()
        let request = state.request(.next)!
        let observationRevision = state.revision

        XCTAssertTrue(state.confirm(
            actualCurrentKey: "B",
            ifCurrentGeneration: request.generation
        ))

        state.reconcile(
            sidebarKeys: ["B", "C"],
            actualCurrentKey: "A",
            observationRevision: observationRevision
        )

        XCTAssertEqual(state.currentKey, "B")
        XCTAssertFalse(state.hasPendingActivation)
    }

    func testFreshObservationResynchronizesWhenNoActivationIsPending() {
        var state = seededState()
        let observationRevision = state.revision

        state.reconcile(
            sidebarKeys: ["A", "B"],
            actualCurrentKey: "C",
            observationRevision: observationRevision
        )

        XCTAssertEqual(state.currentKey, "C")
    }

    func testResetInvalidatesPendingGeneration() {
        var state = seededState()
        let request = state.request(.next)!

        state.reset()

        XCTAssertGreaterThan(state.generation, request.generation)
        XCTAssertNil(state.currentKey)
        XCTAssertFalse(state.hasPendingActivation)
        XCTAssertFalse(state.confirm(
            actualCurrentKey: "B",
            ifCurrentGeneration: request.generation
        ))
    }

    func testNextRequestStartsFromStageObservedAfterFailedActivation() {
        var state = seededState()
        let failedRequest = state.request(.next)!

        XCTAssertTrue(state.resynchronize(
            actualCurrentKey: "A",
            ifCurrentGeneration: failedRequest.generation
        ))

        let nextRequest = state.request(.next)
        XCTAssertEqual(nextRequest?.targetKey, "B")
    }

    func testObservationStartedBeforeFailureCannotUndoResynchronization() {
        var state = seededState()
        let observationRevision = state.revision
        let request = state.request(.next)!

        XCTAssertTrue(state.resynchronize(
            actualCurrentKey: "A",
            ifCurrentGeneration: request.generation
        ))

        state.reconcile(
            sidebarKeys: ["B", "C"],
            actualCurrentKey: "B",
            observationRevision: observationRevision
        )

        XCTAssertEqual(state.currentKey, "A")
    }
}
