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
    OneAnswerSuite.suite,
    ArchiveCircuitSuite.suite,
    ItemStatsCommandSuite.suite,
    AgentSkillSuite.suite,
    RequestCircuitSuite.suite,
    RequestRoadsSuite.suite,
    RequestTaskSuite.suite,
    RequestTargetSuite.suite,
    ProductDeliverSuite.suite,
    DecisionCircuitSuite.suite,
    CardRoadSuite.suite,
    CardStepSuite.suite,
    DecisionEndSuite.suite,
    PlanReviewSuite.suite,
    RequestMigrationSuite.suite,
    RequestRightsSuite.suite,
    ProductReviewSuite.suite,
    WorkFolderSuite.suite,
    RequiredReviewCircuitSuite.suite,
    VerifierThreeSuite.suite,
    SurvivorCircuitSuite.suite,
    ProductCircuitSuite.suite,
    ManualEvalSuite.suite,
    TaskRunnerSuite.suite,
    RoleProbeSuite.suite,
    AgentProbesSuite.suite,
    RoleKeeperSuite.suite,
    RoleKillSuite.suite,
    RoleHireSuite.suite, RoleHireSpendSuite.suite, HelloSpendSuite.suite, SpendOneSuite.suite,
    RoleFilesSuite.suite,
    TeamDeskSuite.suite, TeamLossSuite.suite, CallerSuite.suite, PersonVerbsSuite.suite,
    RoleWorkGivenSuite.suite,
    TeamEditsSuite.suite,
    RoleSetupSuite.suite,
    GoalSuite.suite,
    TeamSuite.suite,
    TeamKeysSuite.suite,
    SeamSuite.suite,
    ArgumentsSuite.suite,
    ExecutorSuite.suite,
    WorkSuite.wakes,
    CheckoutSuite.suite,
    CheckoutSuite.races,
    RunSuite.moves,
    StopSuite.suite,
    RetrySuite.suite,
    RetrySuite.brakes,
    RetrySuite.due,
    AttentionDeskSuite.suite,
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
    WorkCircuitSuite.suite,
    StoreSuite.suite,
    StoreImportSuite.suite,
    StoreCrashSuite.suite,
    EngineContractSuite.suite,
    RunProcessSuite.suite,
    RunScratchSuite.suite,
    RunEndedSuite.suite,
    RunGrantedSuite.suite,
    RunMailSuite.suite,
    MonitorSuite.suite,
    RunHealSuite.suite,
    CallerSuite.suite,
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
    CrewSuite.suite,
    PhoneRoadSuite.suite,
    SpendSuite.suite,
    BudgetEdgeSuite.suite,
    CostEdgeSuite.suite,
    NodeTodaySuite.suite,
    V1Conformance.suite(against: NodeMemoryTarget(mode: .live)),
    V1Conformance.suite(against: NodeMemoryTarget(mode: .files)),
]

exit(TestRunner.runAndReport(suites, filters: TestRunner.filters(in: Array(CommandLine.arguments.dropFirst()))))
