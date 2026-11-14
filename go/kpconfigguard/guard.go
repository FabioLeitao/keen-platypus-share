package kpconfigguard

// Analyze runs trust-model-B detectors on diff JSON (#271).
func Analyze(in DiffInput) Output {
	var findings []Finding
	findings = append(findings, detectConfigFileChanges(in)...)
	findings = append(findings, detectSuppressionMarkers(in)...)
	return Output{Findings: findings}
}

func newFinding(ruleID, path, snapshotSHA string, start, end int, severity, message string) Finding {
	return Finding{
		RuleID:         ruleID,
		Tool:           ToolName,
		ToolSeverity:   severity,
		CandidateState: "suspected",
		Location: struct {
			Path        string `json:"path"`
			StartLine   int    `json:"start_line"`
			EndLine     int    `json:"end_line"`
			SnapshotSHA string `json:"snapshot_sha"`
		}{
			Path:        path,
			StartLine:   start,
			EndLine:     end,
			SnapshotSHA: snapshotSHA,
		},
		Message: message,
	}
}
