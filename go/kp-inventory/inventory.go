package kpinventory

// Evidence is a repo-relative path plus a stable kind label.
type Evidence struct {
	Path string `json:"path"`
	Kind string `json:"kind"`
}

// LanguageEntry groups manifest evidence for one language id.
type LanguageEntry struct {
	ID       string     `json:"id"`
	Evidence []Evidence `json:"evidence"`
}

// ScanSection holds walk counters (no timestamps).
type ScanSection struct {
	FilesSeen         int      `json:"files_seen"`
	DirsSeen          int      `json:"dirs_seen"`
	BytesRead         int64    `json:"bytes_read"`
	Truncated         bool     `json:"truncated"`
	TruncationReasons []string `json:"truncation_reasons,omitempty"`
}

// FrameworkEvidence links a framework id to a manifest path and a stable match token.
type FrameworkEvidence struct {
	Path  string `json:"path"`
	Match string `json:"match"`
}

// FrameworkEntry is an evidence-only framework hint (no vulnerability inference).
type FrameworkEntry struct {
	ID       string              `json:"id"`
	Evidence []FrameworkEvidence `json:"evidence"`
}

// TreeSection is repo-relative inventory metadata (no absolute paths).
type TreeSection struct {
	RootLabel    string           `json:"root_label"`
	Languages    []LanguageEntry  `json:"languages"`
	Manifests    []Evidence       `json:"manifests"`
	Lockfiles    []Evidence       `json:"lockfiles"`
	Frameworks   []FrameworkEntry `json:"frameworks,omitempty"`
	BuildSystems []Evidence       `json:"build_systems"`
	IAC          []Evidence       `json:"iac,omitempty"`
	CI           []Evidence       `json:"ci,omitempty"`
	DataFiles    []Evidence       `json:"data_files,omitempty"`
	Boundaries   []Evidence       `json:"boundaries"`
	Scan         ScanSection      `json:"scan"`
}

// Signal is one machine-usable fact for tool planning.
type Signal struct {
	ID       string   `json:"id"`
	Category string   `json:"category"`
	Paths    []string `json:"paths"`
}

// HostTool describes an adapter on the host (slice 4+ may populate).
type HostTool struct {
	Name      string `json:"name"`
	Available bool   `json:"available"`
	Version   string `json:"version"`
}

// LimitsSection records caps applied during the scan.
type LimitsSection struct {
	MaxFileBytes    int `json:"max_file_bytes"`
	MaxFiles        int `json:"max_files"`
	SkippedSymlinks int `json:"skipped_symlinks"`
}

// Document is the kp-inventory JSON artifact (schema v1 subset).
type Document struct {
	SchemaVersion     string        `json:"schema_version"`
	Tree              TreeSection   `json:"tree"`
	Signals           []Signal      `json:"signals"`
	HostTools         []HostTool    `json:"host_tools"`
	Limits            LimitsSection `json:"limits"`
	DigestTreeSignals string        `json:"digest_tree_signals"`
	DigestHostTools   string        `json:"digest_host_tools"`
}

// InventoryOpts configures inventory scan scope (#295).
type InventoryOpts struct {
	IncludeIgnored bool
}

// Inventory scans root read-only and returns a deterministic document including host adapter probes.
func Inventory(root string) (Document, error) {
	return InventoryWithOpts(root, InventoryOpts{})
}

// InventoryWithOpts honors git-aware scan scope (default excludes git-ignored paths).
func InventoryWithOpts(root string, opts InventoryOpts) (Document, error) {
	scope, err := ResolveScanScope(root, opts.IncludeIgnored)
	if err != nil {
		return Document{}, err
	}
	report, err := WalkFromScope(root, scope)
	if err != nil {
		return Document{}, err
	}
	tree, signals := detectFromWalk(root, report)
	hostTools := ProbeHostTools()
	doc := Document{
		SchemaVersion: "1",
		Tree:          tree,
		Signals:       signals,
		HostTools:     hostTools,
		Limits: LimitsSection{
			MaxFileBytes:    MaxFileReadBytes,
			MaxFiles:        MaxWalkFiles,
			SkippedSymlinks: len(report.SkippedSymlinks),
		},
	}
	doc.DigestTreeSignals = digestTreeSignals(doc.Tree, doc.Signals)
	doc.DigestHostTools = digestHostTools(doc.HostTools)
	return doc, nil
}
