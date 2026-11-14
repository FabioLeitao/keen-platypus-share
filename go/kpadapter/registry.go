package kpadapter

import (
	"sort"

	kpinventory "github.com/DataBoar/keen-platypus/go/kp-inventory"
	"github.com/DataBoar/keen-platypus/go/kpprivacy"
)

// BuiltinAdapterOptions configures the standard adapter map for a code-security run (#232, #235).
type BuiltinAdapterOptions struct {
	HeadSHA              string
	RulesRoot            string
	OfflineVulnDB        *OSVOfflineVulnDB
	Inventory            kpinventory.Document
	Privacy              kpprivacy.Config
	ScanScope            kpinventory.ScanScope
	RuffIsolate          bool
	TrustedRuffConfig    string
	BanditIni            string
	ShellcheckNorc       bool
	ShellcheckRC         string
	GitleaksConfig       string
	GitleaksIgnore       string
	SemgrepIgnoreTree    bool
	SemgrepExcludes      []string
	SemgrepBaseNegation  bool
	OSVConfig            string
	GrypeConfig          string
	ZizmorConfig         string
	ZizmorNoConfig       bool
	TrivyIsolate         bool
	TrivyConfig          string
	TrivyIgnore          string
	HadolintConfig       string
	HadolintNoPragma     bool
	KicsConfig           string
	KicsExcludeGitignore bool
}

// BuiltinAdapterIDs returns every built-in adapter id (sorted). Tests use this to enforce taxonomy coverage.
func BuiltinAdapterIDs() []string {
	ids := []string{
		SemgrepToolName,
		GitleaksToolName,
		OSVScannerToolName,
		GovulncheckToolName,
		GosecToolName,
		HadolintToolName,
		KicsToolName,
		TrivyToolName,
		GrypeToolName,
		OscapToolName,
		LynisToolName,
		AntqToolName,
		ZizmorToolName,
		RuffToolName,
		BanditToolName,
		ShellcheckToolName,
		DataBoarToolName,
	}
	sort.Strings(ids)
	return ids
}

// BuiltinAdapters returns deterministic scanner adapters keyed by inventory plan adapter id.
func BuiltinAdapters(opts BuiltinAdapterOptions) map[string]Adapter {
	head := opts.HeadSHA
	scope := opts.ScanScope
	return map[string]Adapter{
		SemgrepToolName: &SemgrepAdapter{
			HeadSHA: head, RulesRoot: opts.RulesRoot, ScanScope: scope,
			IgnoreTree: opts.SemgrepIgnoreTree, Excludes: opts.SemgrepExcludes,
			BaseIgnoreNegation: opts.SemgrepBaseNegation,
		},
		GitleaksToolName: &GitleaksAdapter{
			HeadSHA: head, ScanScope: scope,
			ConfigPath: opts.GitleaksConfig, IgnorePath: opts.GitleaksIgnore,
		},
		OSVScannerToolName:  &OSVScannerAdapter{HeadSHA: head, OfflineVulnDB: opts.OfflineVulnDB, ScanScope: scope, ConfigPath: opts.OSVConfig},
		GovulncheckToolName: &GovulncheckAdapter{HeadSHA: head, ScanScope: scope},
		GosecToolName:       &GosecAdapter{HeadSHA: head, ScanScope: scope},
		HadolintToolName: &HadolintAdapter{
			HeadSHA: head, ScanScope: scope,
			ConfigPath: opts.HadolintConfig, DisableIgnorePragma: opts.HadolintNoPragma,
		},
		KicsToolName: &KicsAdapter{
			HeadSHA: head, ScanScope: scope,
			ConfigPath: opts.KicsConfig, ExcludeGitignore: opts.KicsExcludeGitignore,
		},
		TrivyToolName: &TrivyAdapter{
			HeadSHA: head, ScanScope: scope,
			Isolate: opts.TrivyIsolate, ConfigPath: opts.TrivyConfig, IgnorePath: opts.TrivyIgnore,
		},
		GrypeToolName: &GrypeAdapter{HeadSHA: head, ScanScope: scope, ConfigPath: opts.GrypeConfig},
		OscapToolName: &OscapAdapter{HeadSHA: head, ScanScope: scope},
		LynisToolName: &LynisAdapter{HeadSHA: head, ScanScope: scope},
		AntqToolName:  &AntqAdapter{HeadSHA: head, ScanScope: scope},
		ZizmorToolName: &ZizmorAdapter{
			HeadSHA: head, ScanScope: scope,
			ConfigPath: opts.ZizmorConfig, NoConfig: opts.ZizmorNoConfig,
		},
		RuffToolName: &RuffAdapter{
			HeadSHA: head, ScanScope: scope,
			Isolate: opts.RuffIsolate, TrustedConfig: opts.TrustedRuffConfig,
		},
		BanditToolName: &BanditAdapter{HeadSHA: head, ScanScope: scope, TrustedIni: opts.BanditIni},
		ShellcheckToolName: &ShellcheckAdapter{
			HeadSHA: head, ScanScope: scope, Norc: opts.ShellcheckNorc, RCFile: opts.ShellcheckRC,
		},
		DataBoarToolName: &DataBoarAdapter{
			HeadSHA:   head,
			Inventory: opts.Inventory,
			Privacy:   opts.Privacy,
		},
	}
}
