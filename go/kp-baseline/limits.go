package kpbaseline

// String field bounds (schema parity; keen-platypus#234).
const (
	MaxLenMission        = 64
	MaxLenRuleID         = 256
	MaxLenToolName       = 128
	MaxLenFindingPath    = 4096
	MaxLenBaselineNote   = 2048
	MaxLenSuppressionWhy = 4096
	MaxLenSuppressionOwn = 256
)

// DefaultBaselineRelPath is the conventional baseline file in the target repository.
const DefaultBaselineRelPath = ".kp/code-security/baseline.json"

// DefaultSuppressionsRelPath is the conventional suppressions file in the target repository.
const DefaultSuppressionsRelPath = ".kp/code-security/suppressions.json"

// DefaultMaxSuppressionDays is used when policy.json omits max_suppression_days (#271-C).
const DefaultMaxSuppressionDays = 365

// MinMaxSuppressionDays and MaxMaxSuppressionDays bound policy.json max_suppression_days.
const MinMaxSuppressionDays = 1
const MaxMaxSuppressionDays = 3650

const missionCodeSecurity = "code-security"
