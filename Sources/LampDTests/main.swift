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
    TaskRunnerSuite.suite,
    RoleProbeSuite.suite,
    AgentProbesSuite.suite,
    RoleKeeperSuite.suite,
    RoleKillSuite.suite,
    RoleHireSuite.suite, RoleHireSpendSuite.suite, Verify4New.suite, Verify4Kill.suite, Verify4Pure.suite, Verify4Hire.suite, Verify4Slice.suite, TaskRoadsSuite.suite, HelloSpendSuite.suite, SpendOneSuite.suite,
    RoleFilesSuite.suite,
    TeamDeskSuite.suite,
    RoleWorkGivenSuite.suite,
    TeamEditsSuite.suite,
    RoleSetupSuite.suite,
    GoalSuite.suite,
    TeamSuite.suite,
    ArgumentsSuite.suite,
    ExecutorSuite.suite,
    StoreSuite.suite,
    StoreImportSuite.suite,
    StoreCrashSuite.suite,
    EngineContractSuite.suite,
    CostLedgerSuite.suite,
    CostCircuitSuite.suite,
    BudgetBookSuite.suite,
    BudgetStopSuite.suite,
    BudgetCircuitSuite.suite,
    CostAccountSuite.suite,
    BudgetAttackSuite.suite,
    BudgetAttackCircuitSuite.suite,
    BudgetRoadsSuite.suite,
    BudgetEdgeSuite.suite,
    CostEdgeSuite.suite,
    RunProcessSuite.suite,
    RunHealSuite.suite,
    RunCircuitSuite.suite,
    ItemRefusalSuite.suite,
    RunInvocationSuite.suite,
    NodeTodaySuite.suite,
    V1Conformance.suite(against: NodeMemoryTarget(mode: .live)),
    V1Conformance.suite(against: NodeMemoryTarget(mode: .files)),
]

let filter = CommandLine.arguments.dropFirst().first
exit(TestRunner.runAndReport(suites, filter: filter))
