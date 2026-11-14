package kpreceipt

// SchemaVersionFieldGates documents optional receipt fields gated by minimum minor version.
// ValidateRunReceipt enforces these gates; docs/RECEIPT_SCHEMA.md must stay aligned.
var SchemaVersionFieldGates = []struct {
	MinMinor int
	Field    string
}{
	{1, "harness"},
	{1, "tools[].digest"},
	{2, "tools[].signal_ids"},
	{2, "inventory_digest"},
	{2, "inventory_truncated"},
	{3, "findings[].confirmations"},
	{3, "candidates_summary"},
	{4, "tools[].coverage_reason"},
	{4, "tools[].module"},
	{4, "findings[].module"},
	{4, "surface"},
	{4, "snapshot_ages"},
	{5, "run_id"},
	{7, "findings[].commit"},
	{7, "findings[].exists_at_head"},
	{8, "inventory_truncation"},
	{9, "findings[].candidate_reason"},
}
