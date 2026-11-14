package kpreview

// StrictTier0Entrypoint lists every surface that must fail closed when
// KP_REVIEW_CLJ_REQUIRED=1 and tier-0 is unavailable (#213).
var StrictTier0Entrypoint = []string{
	"fpc/kp-review (bare path refused; --pr is RunPhased)",
	"go/kpreview.RunReviewCljTier0",
	"fpc/kp-review-phased (RunPhased in kpreviewphased.pas)",
	"fpc/kp-review-phased (RunIssueCore in kpreviewphased.pas, as kp-issue-triage)",
	"tui/kp-tui (runReviewCljTier0)",
}
