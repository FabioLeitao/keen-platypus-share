package kpinventory

// Provisional walk caps for kp-inventory (keen-platypus#231). The operator may tune these
// constants in a future slice; tests assert the current values.
const (
	// MaxFileReadBytes is the most bytes read from any single regular file during a walk.
	MaxFileReadBytes = 64 * 1024
	// MaxWalkFiles is the maximum number of regular files counted before the walk stops.
	MaxWalkFiles = 50_000
	// TruncationFileBytes is the receipt reason when one file exceeds MaxFileReadBytes.
	TruncationFileBytes = "file_bytes"
	// TruncationFileCount is the receipt reason when the walk stops at MaxWalkFiles.
	TruncationFileCount = "file_count"
)
