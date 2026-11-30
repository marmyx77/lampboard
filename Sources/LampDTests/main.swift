import Foundation
import LampBoardCore
import ProtocolConformance
import TestKit
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

// lampd's suite: `LampDTests [filter]`. Scripts/test-lampd.sh runs it on Linux,
// in the pinned toolchain's container; it builds and runs on the Mac too.

if CommandLine.arguments.dropFirst().first == "--store-child" { exit(StoreChild.main(Array(CommandLine.arguments.dropFirst(2)))) }
if CommandLine.arguments.dropFirst().first == "--work-child" { exit(WorkChild.main(Array(CommandLine.arguments.dropFirst(2)))) }
if CommandLine.arguments.dropFirst().first == "--folder-child" { exit(FolderChild.main(Array(CommandLine.arguments.dropFirst(2)))) }
if CommandLine.arguments.dropFirst().first == "--retry-child" { exit(RetryChild.main(Array(CommandLine.arguments.dropFirst(2)))) }
// As lampd itself: what a process that has gone is written is an error, not an end.
signal(SIGPIPE, SIG_IGN)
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
    DeliverySuite.suite,
    ItemDeskSuite.suite,
    ItemModelSuite.suite,
    TaskRunnerSuite.suite,
    RoleProbeSuite.suite,
    AgentProbesSuite.suite,
    RoleKeeperSuite.suite,
    RoleKillSuite.suite,
    RoleHireSuite.suite,
    RoleFilesSuite.suite,
    TeamDeskSuite.suite,
    RoleWorkGivenSuite.suite,
    TeamEditsSuite.suite,
    RoleSetupSuite.suite,
    GoalSuite.suite,
    TeamSuite.suite,
    ArgumentsSuite.suite,
    ExecutorSuite.suite,
    WorkSuite.wakes,
    CheckoutSuite.suite,
    CheckoutSuite.races,
    WorkSessionSuite.suite,
    WorkWakesSuite.assignment,
    WorkWakesSuite.claims,
    WorkCausesSuite.dependencies,
    WorkCausesSuite.clocks,
    WorkCausesSuite.messages,
    WorkKillSuite.suite,
    RunSuite.moves,
    StopSuite.suite,
    RetrySuite.suite,
    RetrySuite.brakes,
    LimitSuite.suite,
    SessionSuite.suite,
    WorkCrashSuite.suite,
    RunLogWriterSuite.suite,
    RunLogDiskSuite.suite,
    RunLogCircuitSuite.suite,
    RunLogKillSuite.suite,
    RunLogBigSuite.suite,
    RunWatchSuite.suite,
    EngineCircuitSuite.suite,
    RecoverySuite.start,
    RecoverySuite.sweeps,
    RecoverySuite.endings,
    RecoverySuite.circuit,
    RecoverySuite.actionsKept,
    WorkCircuitSuite.suite,
    StoreSuite.suite,
    StoreImportSuite.suite,
    StoreCrashSuite.suite,
    EngineContractSuite.suite,
    RunProcessSuite.suite,
    RunHealSuite.suite,
    RunCircuitSuite.suite,
    ItemRefusalSuite.suite,
    RunInvocationSuite.suite,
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
    FolderSuite.suite,
    FolderCaseSuite.suite,
    FolderRemovalSuite.suite,
    FolderWindowSuite.suite,
    FolderCircuitSuite.suite,
    FolderCrashSuite.suite,
    NodeTodaySuite.suite,
    V1Conformance.suite(against: NodeMemoryTarget(mode: .live)),
    V1Conformance.suite(against: NodeMemoryTarget(mode: .files)),
]

let filter = CommandLine.arguments.dropFirst().first
exit(TestRunner.runAndReport(suites, filter: filter))
