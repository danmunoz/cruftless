#if DEBUG
    import CruftlessCore
    import SwiftUI

    #Preview("Request: staged on Overview") {
        MainView(model: AgentRequestPreviewFixtures.stagedOnOverview(), isPreviewFixture: true)
    }

    #Preview("Request: staged while on Detail") {
        MainView(model: AgentRequestPreviewFixtures.stagedOnDetail(), isPreviewFixture: true)
    }

    #Preview("Request: waiting on scan") {
        MainView(model: AgentRequestPreviewFixtures.waitingOnScan(), isPreviewFixture: true)
    }

    #Preview("Request: reviewing in Select Items") {
        MainView(model: AgentRequestPreviewFixtures.reviewingSelection(), isPreviewFixture: true)
    }

    #Preview("Request: reviewing whole location") {
        MainView(model: AgentRequestPreviewFixtures.reviewingWholeLocation(), isPreviewFixture: true)
    }

    #Preview("Request: executing") {
        MainView(model: AgentRequestPreviewFixtures.executing(), isPreviewFixture: true)
    }

    #Preview("Request: withdrawn") {
        MainView(model: AgentRequestPreviewFixtures.withdrawn(), isPreviewFixture: true)
    }

    #Preview("Request: could not apply") {
        MainView(model: AgentRequestPreviewFixtures.couldNotApply(), isPreviewFixture: true)
    }

    #Preview("Request: blocked notice") {
        MainView(model: AgentRequestPreviewFixtures.blocked(), isPreviewFixture: true)
    }

    #Preview("Request: expired") {
        MainView(model: AgentRequestPreviewFixtures.expired(), isPreviewFixture: true)
    }

    #Preview("Request: finished Result") {
        ResultView(
            result: AgentRequestPreviewFixtures.finishedResult,
            freeSpaceDelta: FreeSpaceDelta(before: 2_500_000_000, after: 6_540_000_000),
            agentReport: AgentRequestPreviewFixtures.reportLine,
            onDone: {}
        )
        .frame(width: PopoverMetrics.width)
        .frame(minHeight: PopoverMetrics.contentMinHeight, maxHeight: PopoverMetrics.height)
    }
#endif
