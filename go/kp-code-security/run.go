package kpcodesecurity

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"strings"

	kpbaseline "github.com/DataBoar/keen-platypus/go/kp-baseline"
	kpinventory "github.com/DataBoar/keen-platypus/go/kp-inventory"
	"github.com/DataBoar/keen-platypus/go/kpadapter"
	"github.com/DataBoar/keen-platypus/go/kpbudget"
	"github.com/DataBoar/keen-platypus/go/kpcandidate"
	"github.com/DataBoar/keen-platypus/go/kpconfigguard"
	"github.com/DataBoar/keen-platypus/go/kpinstructions"
	"github.com/DataBoar/keen-platypus/go/kpoffline"
	"github.com/DataBoar/keen-platypus/go/kpperiodic"
	"github.com/DataBoar/keen-platypus/go/kppolicy"
	"github.com/DataBoar/keen-platypus/go/kpprivacy"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
	"github.com/DataBoar/keen-platypus/go/kpreview"
)

const driverVersion = "0.10.1"

// armTrustedReview copies ruff, bandit, shellcheck, gitleaks, semgrep,
// osv-scanner, grype, zizmor, trivy, hadolint, and kics config from baseSHA onto opts.
// baseSHA must be the hex commit the snapshot already resolved.
// cleanup removes the private copies. A missing ruff file still sets
// RuffIsolate. A missing .shellcheckrc sets ShellcheckNorc. Bandit always
// receives an ini path (the base file, or an empty ini).
func armTrustedReview(root, baseSHA string, opts *kpadapter.BuiltinAdapterOptions) (cleanup func(), err error) {
	cfgPath, ruffCleanup, matErr := kpadapter.MaterializeTrustedRuffConfig(root, baseSHA)
	if matErr != nil {
		return nil, matErr
	}
	reviewCfg, reviewErr := kpadapter.MaterializeTrustedReviewConfig(root, baseSHA)
	if reviewErr != nil {
		if ruffCleanup != nil {
			ruffCleanup()
		}
		return nil, reviewErr
	}
	secretCfg, secretErr := kpadapter.MaterializeTrustedSecretConfig(root, baseSHA)
	if secretErr != nil {
		if ruffCleanup != nil {
			ruffCleanup()
		}
		reviewCfg.Cleanup()
		return nil, secretErr
	}
	opts.RuffIsolate = true
	opts.TrustedRuffConfig = cfgPath
	opts.BanditIni = reviewCfg.BanditIni
	if reviewCfg.ShellcheckRC != "" {
		opts.ShellcheckRC = reviewCfg.ShellcheckRC
		opts.ShellcheckNorc = false
	} else {
		opts.ShellcheckRC = ""
		opts.ShellcheckNorc = true
	}
	opts.GitleaksConfig = secretCfg.GitleaksConfig
	opts.GitleaksIgnore = secretCfg.GitleaksIgnore
	opts.SemgrepIgnoreTree = true
	opts.SemgrepExcludes = secretCfg.SemgrepExcludes
	opts.SemgrepBaseNegation = secretCfg.SemgrepBaseNegation
	supplyCfg, supplyErr := kpadapter.MaterializeTrustedSupplyConfig(root, baseSHA)
	if supplyErr != nil {
		if ruffCleanup != nil {
			ruffCleanup()
		}
		reviewCfg.Cleanup()
		secretCfg.Cleanup()
		return nil, supplyErr
	}
	opts.OSVConfig = supplyCfg.OSVConfig
	opts.GrypeConfig = supplyCfg.GrypeConfig
	zizmorCfg, zizmorErr := kpadapter.MaterializeTrustedZizmorConfig(root, baseSHA)
	if zizmorErr != nil {
		if ruffCleanup != nil {
			ruffCleanup()
		}
		reviewCfg.Cleanup()
		secretCfg.Cleanup()
		supplyCfg.Cleanup()
		return nil, zizmorErr
	}
	opts.ZizmorConfig = zizmorCfg.ConfigPath
	opts.ZizmorNoConfig = zizmorCfg.NoConfig
	trivyCfg, trivyErr := kpadapter.MaterializeTrustedTrivyConfig(root, baseSHA)
	if trivyErr != nil {
		if ruffCleanup != nil {
			ruffCleanup()
		}
		reviewCfg.Cleanup()
		secretCfg.Cleanup()
		supplyCfg.Cleanup()
		zizmorCfg.Cleanup()
		return nil, trivyErr
	}
	opts.TrivyIsolate = trivyCfg.Isolate
	opts.TrivyConfig = trivyCfg.ConfigPath
	opts.TrivyIgnore = trivyCfg.IgnorePath
	hadolintCfg, hadolintErr := kpadapter.MaterializeTrustedHadolintConfig(root, baseSHA)
	if hadolintErr != nil {
		if ruffCleanup != nil {
			ruffCleanup()
		}
		reviewCfg.Cleanup()
		secretCfg.Cleanup()
		supplyCfg.Cleanup()
		zizmorCfg.Cleanup()
		trivyCfg.Cleanup()
		return nil, hadolintErr
	}
	opts.HadolintConfig = hadolintCfg.ConfigPath
	opts.HadolintNoPragma = true
	kicsCfg, kicsErr := kpadapter.MaterializeTrustedKicsConfig(root, baseSHA)
	if kicsErr != nil {
		if ruffCleanup != nil {
			ruffCleanup()
		}
		reviewCfg.Cleanup()
		secretCfg.Cleanup()
		supplyCfg.Cleanup()
		zizmorCfg.Cleanup()
		trivyCfg.Cleanup()
		hadolintCfg.Cleanup()
		return nil, kicsErr
	}
	opts.KicsConfig = kicsCfg.ConfigPath
	opts.KicsExcludeGitignore = true
	return func() {
		if ruffCleanup != nil {
			ruffCleanup()
		}
		reviewCfg.Cleanup()
		secretCfg.Cleanup()
		supplyCfg.Cleanup()
		zizmorCfg.Cleanup()
		trivyCfg.Cleanup()
		hadolintCfg.Cleanup()
		kicsCfg.Cleanup()
	}, nil
}

// RunOptions configures a code-security run.
type RunOptions struct {
	Root                        string
	OutDir                      string
	InstructionsRoot            string
	BaseRef                     string
	DevTrustWorkingTreeManifest bool
	ValidateCandidates          bool
	BudgetSeconds               int
	MaxParallel                 int
	IncludeIgnored              bool
	Surface                     kpreceipt.RunSurface
	HistoryDir                  string
	OfflineBundle               string
	Policy                      kppolicy.Policy
	Deps                        RunDeps
	// Warn receives tool pin-drift lines. Nil discards them.
	Warn io.Writer
}

// RunDeps injects collaborators for hermetic tests.
type RunDeps struct {
	Inventory           func(root string) (kpinventory.Document, error)
	Plan                func(doc kpinventory.Document) []kpinventory.ToolPlanEntry
	Snapshot            func(root, baseRef, policyDigest string) (kpadapter.Snapshot, error)
	Runner              *kpadapter.Runner
	CandidateValidators []kpcandidate.CandidateValidator
}

// RunResult is the outcome of Run.
type RunResult struct {
	Receipt   *kpreceipt.RunReceipt
	Policy    kppolicy.Policy
	ScanScope kpinventory.ScanScope
}

// Run executes inventory → plan → adapters → receipt and writes outputs under OutDir.
func Run(ctx context.Context, opts RunOptions) (RunResult, error) {
	if opts.Root == "" || opts.OutDir == "" {
		return RunResult{}, fmt.Errorf("kp-code-security: --root and --out are required")
	}
	if err := validateRunSurfaceFlags(opts.Surface, strings.TrimSpace(opts.BaseRef)); err != nil {
		return RunResult{}, err
	}
	var offlineBundle *kpoffline.Bundle
	if dir := strings.TrimSpace(opts.OfflineBundle); dir != "" {
		b, loadErr := kpoffline.Load(dir)
		if loadErr != nil {
			return RunResult{}, fmt.Errorf("kp-code-security: offline bundle: %w", loadErr)
		}
		offlineBundle = b
	}
	ctx, cancel := kpbudget.WithSeconds(ctx, opts.BudgetSeconds)
	defer cancel()
	policy := opts.Policy
	if policy.Mode == "" {
		if ref := strings.TrimSpace(opts.BaseRef); ref != "" {
			p, err := kppolicy.LoadAtRef(opts.Root, ref)
			if err != nil {
				return RunResult{}, err
			}
			policy = p
		} else if !kppolicy.FilePresent(opts.Root) {
			policy = kppolicy.Default()
		} else {
			p, err := kppolicy.Load(opts.Root)
			if err != nil {
				return RunResult{}, err
			}
			policy = p
		}
	}
	bundle, err := kpinstructions.ForCodeSecurityRun(
		opts.InstructionsRoot,
		opts.Root,
		opts.BaseRef,
		opts.DevTrustWorkingTreeManifest,
		opts.ValidateCandidates,
		policy,
	)
	if err != nil {
		return RunResult{}, err
	}
	policy.InstructionsDigest = bundle.Digest()
	scanScope, err := kpinventory.ResolveScanScope(opts.Root, opts.IncludeIgnored)
	if err != nil {
		return RunResult{}, err
	}
	deps := opts.Deps
	if deps.Inventory == nil {
		deps.Inventory = func(root string) (kpinventory.Document, error) {
			return kpinventory.InventoryWithOpts(root, kpinventory.InventoryOpts{IncludeIgnored: opts.IncludeIgnored})
		}
	}
	if deps.Plan == nil {
		deps.Plan = func(doc kpinventory.Document) []kpinventory.ToolPlanEntry {
			return kpinventory.PlanTools(doc, kpinventory.MissionCodeSecurity)
		}
	}
	if deps.Snapshot == nil {
		deps.Snapshot = SnapshotFromGit
	}
	doc, err := deps.Inventory(opts.Root)
	if err != nil {
		return RunResult{}, err
	}
	snap, err := deps.Snapshot(opts.Root, opts.BaseRef, policy.InstructionsDigest)
	if err != nil {
		return RunResult{}, err
	}
	plan := deps.Plan(doc)
	runner := deps.Runner
	if runner == nil {
		privacyCfg := kpprivacy.Config{
			HeadSHA:                  snap.HeadSHA,
			AllowWorkingTreeManifest: opts.DevTrustWorkingTreeManifest,
		}
		if ref := strings.TrimSpace(opts.BaseRef); ref != "" {
			privacyCfg.TrustedRef = ref
		}
		adapterOpts := kpadapter.BuiltinAdapterOptions{
			HeadSHA:   snap.HeadSHA,
			Inventory: doc,
			Privacy:   privacyCfg,
			ScanScope: scanScope,
		}
		if ref := strings.TrimSpace(opts.BaseRef); ref != "" {
			// opts.BaseRef may be a symbolic name (origin/main). The snapshot
			// already resolved it with rev-parse. Materialize accepts only
			// that hex SHA.
			cleanup, armErr := armTrustedReview(opts.Root, snap.BaseSHA, &adapterOpts)
			if armErr != nil {
				return RunResult{}, armErr
			}
			if cleanup != nil {
				defer cleanup()
			}
		}
		if offlineBundle != nil {
			adapterOpts.RulesRoot = offlineBundle.RulesRoot
			if offlineBundle.VulnDB != nil {
				adapterOpts.OfflineVulnDB = &kpadapter.OSVOfflineVulnDB{
					Name:       offlineBundle.VulnDB.Name,
					CacheHome:  offlineBundle.VulnDB.CacheHome,
					CapturedAt: offlineBundle.VulnDB.CapturedAt,
				}
			}
		}
		runner = &kpadapter.Runner{
			Adapters:    kpadapter.BuiltinAdapters(adapterOpts),
			Resolve:     kpadapter.NewLookPathResolver(),
			Timeout:     kpadapter.DefaultAdapterTimeout,
			MaxParallel: opts.MaxParallel,
			Warn:        opts.Warn,
		}
	} else if opts.MaxParallel > 0 {
		runner.MaxParallel = opts.MaxParallel
	}
	receipt, err := runner.Run(ctx, kpadapter.RunRequest{
		Root:      opts.Root,
		Inventory: doc,
		Plan:      plan,
		Snapshot:  snap,
		ScanScope: scanScope,
	})
	if err != nil {
		return RunResult{}, err
	}
	if strings.TrimSpace(opts.BaseRef) != "" {
		if err := attachConfigGuard(receipt, opts.Root, opts.BaseRef); err != nil {
			return RunResult{}, err
		}
	}
	denyVacuousClojureSCA(receipt)
	if err := attachInventoryCoverage(receipt, opts.Root, doc); err != nil {
		return RunResult{}, err
	}
	if offlineBundle != nil {
		ages, err := offlineBundle.SnapshotAges(receipt.Timings.FinishedAt)
		if err != nil {
			return RunResult{}, err
		}
		receipt.SnapshotAges = ages
		ensureSchemaMinorAtLeast(receipt, 4)
	}
	if opts.ValidateCandidates {
		if err := applyCandidateValidation(ctx, receipt, deps.CandidateValidators, opts.Root); err != nil {
			return RunResult{}, err
		}
	}
	applyPeriodicReceipt(receipt, opts.Surface)
	var classification *kpbaseline.Classification
	var priorProposed map[string]string
	if opts.Surface == kpreceipt.SurfacePeriodic {
		if dir := strings.TrimSpace(opts.HistoryDir); dir != "" {
			priorProposed, err = kpperiodic.LoadProposedFingerprints(dir)
			if err != nil {
				return RunResult{}, err
			}
		}
		class, err := classifyPeriodicFindings(opts.Root, snap.HeadSHA, policy, receipt.Findings)
		if err != nil {
			return RunResult{}, err
		}
		classification = &class
	}
	ensureRunIDForContent(receipt)
	receipt.SchemaVersion = kpreceipt.SchemaVersionForContent(receipt)
	if err := kpreceipt.ValidateRunReceipt(receipt); err != nil {
		return RunResult{}, err
	}
	if err := WriteRunOutputs(opts.OutDir, receipt, OutputOptions{
		DriverVersion:    driverVersion,
		Classification:   classification,
		ScanScopeSummary: scanScope.SummaryLine(),
	}); err != nil {
		return RunResult{}, err
	}
	var newlyProposed []string
	if opts.Surface == kpreceipt.SurfacePeriodic && classification != nil {
		propOpts := proposalWriteOptions{}
		if priorProposed != nil {
			propOpts.PriorProposed = priorProposed
		}
		newlyProposed, err = writeProposals(opts.OutDir, *classification, propOpts)
		if err != nil {
			return RunResult{}, err
		}
	}
	if dir := strings.TrimSpace(opts.HistoryDir); dir != "" {
		data, err := json.MarshalIndent(receipt, "", "  ")
		if err != nil {
			return RunResult{}, err
		}
		data = append(data, '\n')
		if err := kpperiodic.AppendRun(dir, receipt, data, newlyProposed); err != nil {
			return RunResult{}, err
		}
	}
	return RunResult{Receipt: receipt, Policy: policy, ScanScope: scanScope}, nil
}

func attachConfigGuard(receipt *kpreceipt.RunReceipt, root, baseRef string) error {
	changed, err := kpreview.GitDiffNameStatus(root, baseRef)
	if err != nil {
		return err
	}
	added, err := kpreview.GitDiffAdded(root, baseRef)
	if err != nil {
		return err
	}
	files := make([]kpconfigguard.ChangedFile, 0, len(changed))
	for _, row := range changed {
		files = append(files, kpconfigguard.ChangedFile{Status: row.Status, Filename: row.Filename})
	}
	out := kpconfigguard.Analyze(kpconfigguard.DiffInput{
		BaseSHA:      receipt.BaseSHA,
		HeadSHA:      receipt.HeadSHA,
		ChangedFiles: files,
		AddedLines:   added,
	})
	receipt.Findings = append(receipt.Findings, kpconfigguard.ToReceiptFindings(out.Findings)...)
	receipt.Tools = append(receipt.Tools, kpreceipt.ToolRecord{
		Name:           kpconfigguard.ToolName,
		Version:        "dev",
		Coverage:       kpreceipt.CoverageCompleted,
		CoverageReason: fmt.Sprintf("files=%d lines=%d", len(files), len(added)),
	})
	return nil
}
