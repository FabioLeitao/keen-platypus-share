package kpreceipt

// Coverage rows kp-code-security adds next to the adapters. They reuse existing receipt fields,
// so a consumer at any minor that knows coverage_reason (1.4) reads them unchanged.
const (
	// ToolBaseImageEOL reports Dockerfile base images past end of life (#443).
	ToolBaseImageEOL = "kp-base-image-eol"
	// ToolLanguageCoverage reports languages seen by extension that emit no signal (#442).
	ToolLanguageCoverage = "kp-language-coverage"
)
