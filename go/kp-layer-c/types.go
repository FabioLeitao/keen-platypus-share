package main

const (
	ReasonMissingVerbatim = "MISSING_VERBATIM"
	ReasonTechMismatch    = "TECH_MISMATCH"
	ReasonScopeInvariant  = "SCOPE_INVARIANT"
)

type Evidence struct {
	Verbatim        string `json:"verbatim"`
	Tool            string `json:"tool"`
	ObservedVersion string `json:"observed_version"`
	Product         string `json:"product"`
	Fingerprint     string `json:"fingerprint"`
	Whatweb         string `json:"whatweb"`
	PortObserved    string `json:"port_observed"`
	HeaderObserved  string `json:"header_observed"`
}

type Location struct {
	URI  string `json:"uri"`
	Line int    `json:"line,omitempty"`
}

type Finding struct {
	FindingID string     `json:"finding_id"`
	RuleID    string     `json:"rule_id"`
	Level     string     `json:"level,omitempty"`
	Message   string     `json:"message"`
	Locations []Location `json:"locations"`
	Evidence  Evidence   `json:"evidence"`
}

type Envelope struct {
	Findings []Finding `json:"findings"`
}

type LayerCResult struct {
	FindingID   string   `json:"finding_id"`
	Status      string   `json:"status"` // pass | flag
	ReasonCodes []string `json:"reason_codes"`
	Finding     Finding  `json:"finding"`
}

type LayerCReport struct {
	Tool     string         `json:"tool"`
	Target   string         `json:"target,omitempty"`
	Findings []LayerCResult `json:"findings"`
}
