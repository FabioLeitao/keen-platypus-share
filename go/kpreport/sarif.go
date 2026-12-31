package kpreport

import (
	"encoding/json"
	"fmt"
	"strconv"
	"strings"

	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

const (
	sarifSchemaURL              = "https://json.schemastore.org/sarif-2.1.0.json"
	sarifVersion                = "2.1.0"
	driverName                  = "keen-platypus-code-security"
	driverInfoURI               = "https://github.com/DataBoar/keen-platypus"
	sarifRuleCoverageIncomplete = "kp/coverage-incomplete"
)

// RenderSARIF emits a pure SARIF 2.1.0 document from a run receipt (#236).
func RenderSARIF(receipt *kpreceipt.RunReceipt, opts Options) ([]byte, error) {
	if receipt == nil {
		return nil, fmt.Errorf("kpreport: nil receipt")
	}
	driverVersion := strings.TrimSpace(opts.DriverVersion)
	if driverVersion == "" {
		driverVersion = "0.0.0-dev"
	}
	verdict := receipt.Verdict()
	run := sarifRun{
		Tool: sarifTool{
			Driver: sarifDriver{
				Name:           driverName,
				Version:        driverVersion,
				InformationURI: driverInfoURI,
			},
		},
		Properties: map[string]interface{}{
			"kp_verdict":  string(verdict),
			"kp_complete": receipt.Complete(),
		},
		Invocations: make([]sarifInvocation, 0, len(receipt.Tools)),
		Results:     []sarifResult{},
	}
	for _, tool := range receipt.Tools {
		inv := sarifInvocation{
			ExecutionSuccessful: tool.Coverage == kpreceipt.CoverageCompleted,
			Properties: map[string]string{
				"kp_tool":     tool.Name,
				"kp_coverage": string(tool.Coverage),
			},
		}
		if tool.Version != "" {
			inv.Properties["kp_tool_version"] = tool.Version
		}
		if tool.Coverage != kpreceipt.CoverageCompleted {
			text := fmt.Sprintf("tool %s coverage %s", tool.Name, tool.Coverage)
			if notice := coverageNoticeText(tool); notice != "" {
				text += ": " + notice
			}
			inv.ToolExecutionNotifications = []sarifNotification{{
				Descriptor: sarifDescriptor{ID: "kp/coverage-" + string(tool.Coverage)},
				Level:      "error",
				Message:    sarifText{Text: text},
			}}
		}
		run.Invocations = append(run.Invocations, inv)
	}
	rules := map[string]sarifRule{}
	for _, f := range receipt.Findings {
		if kpreceipt.FindingAffectsVerdict(f) {
			appendActiveSARIFResult(&run, rules, f)
		} else {
			appendSuppressedSARIFResult(&run, rules, f)
		}
	}
	if verdict == kpreceipt.VerdictIncomplete {
		appendCoverageIncompleteResult(&run, rules, receipt)
	}
	if len(rules) > 0 {
		run.Tool.Driver.Rules = make([]sarifRule, 0, len(rules))
		for _, r := range rules {
			run.Tool.Driver.Rules = append(run.Tool.Driver.Rules, r)
		}
	}
	doc := sarifDocument{
		Schema:  sarifSchemaURL,
		Version: sarifVersion,
		Runs:    []sarifRun{run},
	}
	return json.MarshalIndent(doc, "", "  ")
}

func appendActiveSARIFResult(run *sarifRun, rules map[string]sarifRule, f kpreceipt.Finding) {
	level := severityToSARIFLevel(f.ToolSeverity)
	ensureSARIFRule(rules, f.RuleID)
	run.Results = append(run.Results, sarifResultFromFinding(f, level, nil))
}

func appendSuppressedSARIFResult(run *sarifRun, rules map[string]sarifRule, f kpreceipt.Finding) {
	level := severityToSARIFLevel(f.ToolSeverity)
	ensureSARIFRule(rules, f.RuleID)
	kind := "external"
	if f.CandidateState == kpreceipt.CandidateDismissed {
		kind = "inSource"
	}
	run.Results = append(run.Results, sarifResultFromFinding(f, level, []sarifSuppression{{
		Kind: kind,
	}}))
}

func appendCoverageIncompleteResult(run *sarifRun, rules map[string]sarifRule, receipt *kpreceipt.RunReceipt) {
	var names, notices []string
	for _, tool := range receipt.Tools {
		if tool.Coverage != kpreceipt.CoverageCompleted && tool.Coverage != kpreceipt.CoverageNotApplicable {
			names = append(names, tool.Name+":"+string(tool.Coverage))
			if notice := coverageNoticeText(tool); notice != "" {
				notices = append(notices, notice)
			}
		}
	}
	msg := "coverage incomplete"
	if len(names) > 0 {
		msg = "coverage incomplete: " + strings.Join(names, ", ")
	}
	if len(notices) > 0 {
		msg += ". " + strings.Join(notices, " ")
	}
	ensureSARIFRule(rules, sarifRuleCoverageIncomplete)
	run.Results = append(run.Results, sarifResult{
		RuleID:  sarifRuleCoverageIncomplete,
		Level:   "error",
		Message: sarifText{Text: msg},
		Properties: map[string]string{
			"kp_synthetic": "coverage-incomplete",
		},
	})
}

func ensureSARIFRule(rules map[string]sarifRule, ruleID string) {
	if _, ok := rules[ruleID]; !ok {
		rules[ruleID] = sarifRule{
			ID:               ruleID,
			Name:             ruleID,
			ShortDescription: sarifText{Text: ruleID},
		}
	}
}

func sarifResultFromFinding(f kpreceipt.Finding, level string, suppressions []sarifSuppression) sarifResult {
	uri := sarifArtifactURI(f.Location.Path)
	loc := sarifLocation{
		PhysicalLocation: sarifPhysicalLocation{
			ArtifactLocation: sarifArtifactLocation{
				URI:       uri,
				URIBaseID: sarifSrcRootBaseID,
			},
			Region: sarifRegion{
				StartLine: f.Location.StartLine,
				EndLine:   f.Location.EndLine,
			},
		},
	}
	res := sarifResult{
		RuleID: f.RuleID,
		Level:  level,
		Message: sarifText{
			Text: fmt.Sprintf("%s reported %s", f.Tool, f.RuleID),
		},
		Locations: []sarifLocation{loc},
		Properties: map[string]string{
			"kp_tool":            f.Tool,
			"kp_candidate_state": string(f.CandidateState),
		},
	}
	if f.Commit != "" {
		short := f.Commit
		if len(short) > 12 {
			short = short[:12]
		}
		res.Properties["kp_commit"] = f.Commit
		res.Properties["kp_commit_short"] = short
	}
	if f.ExistsAtHead != nil {
		res.Properties["kp_exists_at_head"] = strconv.FormatBool(*f.ExistsAtHead)
	}
	if len(suppressions) > 0 {
		res.Suppressions = suppressions
	}
	return res
}

func severityToSARIFLevel(sev string) string {
	switch strings.ToLower(strings.TrimSpace(sev)) {
	case "critical", "high", "error":
		return "error"
	case "medium", "warning", "warn":
		return "warning"
	case "low", "info", "note", "informational":
		return "note"
	default:
		return "error"
	}
}

type sarifDocument struct {
	Schema  string     `json:"$schema"`
	Version string     `json:"version"`
	Runs    []sarifRun `json:"runs"`
}

type sarifRun struct {
	Tool        sarifTool              `json:"tool"`
	Invocations []sarifInvocation      `json:"invocations"`
	Results     []sarifResult          `json:"results"`
	Properties  map[string]interface{} `json:"properties,omitempty"`
}

type sarifTool struct {
	Driver sarifDriver `json:"driver"`
}

type sarifDriver struct {
	Name           string      `json:"name"`
	Version        string      `json:"version"`
	InformationURI string      `json:"informationUri"`
	Rules          []sarifRule `json:"rules,omitempty"`
}

type sarifRule struct {
	ID               string    `json:"id"`
	Name             string    `json:"name,omitempty"`
	ShortDescription sarifText `json:"shortDescription,omitempty"`
}

type sarifInvocation struct {
	ExecutionSuccessful        bool                `json:"executionSuccessful"`
	Properties                 map[string]string   `json:"properties,omitempty"`
	ToolExecutionNotifications []sarifNotification `json:"toolExecutionNotifications,omitempty"`
}

type sarifNotification struct {
	Descriptor sarifDescriptor `json:"descriptor"`
	Level      string          `json:"level"`
	Message    sarifText       `json:"message"`
}

type sarifDescriptor struct {
	ID string `json:"id"`
}

type sarifResult struct {
	RuleID       string             `json:"ruleId"`
	Level        string             `json:"level"`
	Message      sarifText          `json:"message"`
	Locations    []sarifLocation    `json:"locations,omitempty"`
	Properties   map[string]string  `json:"properties,omitempty"`
	Suppressions []sarifSuppression `json:"suppressions,omitempty"`
}

type sarifSuppression struct {
	Kind string `json:"kind"`
}

type sarifText struct {
	Text string `json:"text"`
}

type sarifLocation struct {
	PhysicalLocation sarifPhysicalLocation `json:"physicalLocation"`
}

type sarifPhysicalLocation struct {
	ArtifactLocation sarifArtifactLocation `json:"artifactLocation"`
	Region           sarifRegion           `json:"region"`
}

type sarifArtifactLocation struct {
	URI       string `json:"uri"`
	URIBaseID string `json:"uriBaseId,omitempty"`
}

type sarifRegion struct {
	StartLine int `json:"startLine"`
	EndLine   int `json:"endLine"`
}
