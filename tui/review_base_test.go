package main

import "testing"

func TestStartBaseReviewValidatesRef(t *testing.T) {
	m := initialModel()
	m.reviewBaseRefInput.SetValue("")
	got, cmd := m.startBaseReview()
	if cmd != nil || got.reviewFormErr == "" {
		t.Fatalf("cmd=%v err=%q", cmd, got.reviewFormErr)
	}
	m = initialModel()
	m.reviewBaseRefInput.SetValue("-bad")
	got, cmd = m.startBaseReview()
	if cmd != nil || got.reviewFormErr == "" {
		t.Fatalf("cmd=%v err=%q", cmd, got.reviewFormErr)
	}
}

func TestStartBaseReviewBuildsArgv(t *testing.T) {
	fakeToolsDir(t, "kp-review-phased")
	t.Setenv("KP_TUI_FAKE_STREAM", "1")
	m := initialModel()
	m.reviewAllowExternal = true
	m.reviewBaseRefInput.SetValue("origin/main")
	got, cmd := m.startBaseReview()
	if cmd == nil || !got.reviewBaseMode || !got.reviewLoading {
		t.Fatalf("cmd=%v base=%v loading=%v", cmd, got.reviewBaseMode, got.reviewLoading)
	}
}
