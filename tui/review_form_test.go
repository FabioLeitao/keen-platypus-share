package main

import "testing"

func TestStrongPRFormErrorVocabulary(t *testing.T) {
	if strongPRFormError("", "1") != strongPRFormEmptyMsg {
		t.Fatal("empty repo")
	}
	if strongPRFormError("a/b", "") != strongPRFormEmptyMsg {
		t.Fatal("empty pr")
	}
	if strongPRFormError("-x/y", "1") == "" {
		t.Fatal("invalid slug")
	}
	if strongPRFormError("DataBoar/keen-platypus", "251") != "" {
		t.Fatal("valid input")
	}
}

func TestStrongPRFormEmptyShowsErrorNoCmd(t *testing.T) {
	m := initialModel()
	got, cmd := m.startStrongPRReview()
	if cmd != nil || got.reviewFormErr != strongPRFormEmptyMsg || got.reviewStarted {
		t.Fatalf("cmd=%v formErr=%q started=%v", cmd, got.reviewFormErr, got.reviewStarted)
	}
}

func TestStrongPRFormInvalidSlugShowsErrorNoCmd(t *testing.T) {
	m := initialModel()
	m.reviewRepoInput.SetValue("-x/y")
	m.reviewPRInput.SetValue("1")
	got, cmd := m.startStrongPRReview()
	if cmd != nil || got.reviewFormErr == "" || got.reviewStarted {
		t.Fatalf("cmd=%v formErr=%q started=%v", cmd, got.reviewFormErr, got.reviewStarted)
	}
}

func TestStrongPRFormValidStartsStream(t *testing.T) {
	fakeToolsDir(t, "kp-review-phased")
	t.Setenv("KP_TUI_FAKE_STREAM", "1")
	m := initialModel()
	m.reviewRepoInput.SetValue("DataBoar/keen-platypus")
	m.reviewPRInput.SetValue("251")
	got, cmd := m.startStrongPRReview()
	if cmd == nil || !got.reviewStarted || !got.reviewLoading {
		t.Fatalf("cmd=%v started=%v loading=%v", cmd, got.reviewStarted, got.reviewLoading)
	}
}
