/// One 100% mutation gate for the Zuraffa v8 repos.
///
/// `zorphy`, `zuraffa_core` and `zuraffa_codegen` each keep a
/// `mutation-scope.xml`; this package owns everything that reads it, partitions
/// it and grades the sweep, so the gate cannot drift into three forked
/// implementations with three shard counts again.
library;

export 'src/evidence_grade.dart'
    show
        EvidenceGrade,
        parseEvidenceGrade,
        EvidenceGradeCounts,
        EvidenceGradeDescribe;
export 'src/gate_command.dart'
    show
        GateCommand,
        GhRunner,
        GhSurvivorIssueBackend,
        ProbeRunner,
        PubGetRunner,
        SweepRunner,
        SurvivorIssueBackend;
export 'src/measure_plan.dart' show MeasurePlan, MeasureProgress, MeasureShard;
export 'src/mutation_exclusions.dart'
    show
        ExclusionProbe,
        ExclusionVerdict,
        ExclusionViolation,
        Exclusions,
        MutationExclusion,
        parseExclusionProbes,
        parseExclusions,
        renderProbe;
export 'src/mutation_grade.dart'
    show
        JsonMutationReport,
        MutantResult,
        MutationGrade,
        parseMutationGrade,
        MutantResultMembers,
        MutationGradeMembers;
export 'src/mutation_scope.dart'
    show MutationScope, ScopeExclusion, wellFormedComments;
export 'src/mutation_survey.dart' show MutationSurvey;
export 'src/scope_namespace.dart' show ScopeNamespace;
export 'src/survivor_issues.dart'
    show
        SurvivorIssue,
        mutantKey,
        mutatorLabel,
        survivorIssueLabel,
        survivorIssues,
        survivorMarker;
export 'src/mutation_weights.dart' show MutationWeights;
export 'src/shard_aggregate.dart'
    show
        CertificationDecision,
        CertificationEvidence,
        ShardAggregate,
        ShardEvidence,
        certificationContext,
        decideCertification;
export 'src/shard_plan.dart' show ShardPlan, ShardUnit;
export 'src/workspace.dart' show Workspace, WorkspacePackage;
