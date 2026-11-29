import Foundation
import LampBoardCore
import ProtocolConformance
import TestKit

// lampd's suite: `LampDTests [filter]`. Scripts/test-lampd.sh runs it on Linux,
// in the pinned toolchain's container; it builds and runs on the Mac too.

if CommandLine.arguments.dropFirst().first == "--store-child" { exit(StoreChild.main(Array(CommandLine.arguments.dropFirst(2)))) }
setvbuf(stdout, nil, _IOLBF, 0)
Instrument.prove()

let suites: [TestSuite] = [
    DevicesSuite.suite,
    NodeSourceSuite.suite,
    PushSuite.suite,
    TeeSuite.suite,
    MacLinkSuite.suite,
    SmallSuites.preferences,
    SmallSuites.projects,
    SmallSuites.moves,
    SmallSuites.config,
    SmallSuites.replay,
    RegistroStoreSuite.suite,
    AnswerCourierSuite.suite,
    ItemDeskSuite.suite,
    ItemModelSuite.suite,
    ItemStatsCommandSuite.suite,
    AgentSkillSuite.suite,
    RequestCircuitSuite.suite,
    RequestRoadsSuite.suite,
    RequestTaskSuite.suite,
    RequestTargetSuite.suite,
    ProductDeliverSuite.suite,
    DecisionCircuitSuite.suite,
    DecisionEndSuite.suite,
    ProductCircuitSuite.suite,
    ManualEvalSuite.suite,
    TaskRunnerSuite.suite,
    RoleProbeSuite.suite,
    AgentProbesSuite.suite,
    RoleKeeperSuite.suite,
    RoleFilesSuite.suite,
    GoalSuite.suite,
    TeamSuite.suite,
    ArgumentsSuite.suite,
    ExecutorSuite.suite,
    RunLogWriterSuite.suite,
    RunLogDiskSuite.suite,
    RunLogCircuitSuite.suite,
    RunLogKillSuite.suite,
    RunLogBigSuite.suite,
    RunWatchSuite.suite,
    StoreSuite.suite,
    StoreImportSuite.suite,
    StoreCrashSuite.suite,
    EngineContractSuite.suite,
    RunProcessSuite.suite,
    RunHealSuite.suite,
    AgentRunSuite.suite,
    CodexAgentSuite.suite,
    CodexAgentSuite.activity,
    CodexQuotaProbeSuite.suite,
    RunTokenCircuitSuite.suite,
    CallerSuite.suite,
    RunCircuitSuite.suite,
    ItemRefusalSuite.suite,
    RunInvocationSuite.suite,
    NodeTodaySuite.suite,
    V1Conformance.suite(against: NodeMemoryTarget(mode: .live)),
    V1Conformance.suite(against: NodeMemoryTarget(mode: .files)),
]

let filter = CommandLine.arguments.dropFirst().first
exit(TestRunner.runAndReport(suites, filter: filter))
