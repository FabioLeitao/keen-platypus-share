package main

import (
	"context"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"syscall"
	"testing"
	"time"

	tea "github.com/charmbracelet/bubbletea"
)

func TestLineRingBound(t *testing.T) {
	r := newLineRing(3)
	for i := 0; i < 10; i++ {
		r.AddLine("line" + strconv.Itoa(i))
	}
	if r.TotalLines() != 3 {
		t.Fatalf("total %d", r.TotalLines())
	}
	last := r.Last(2)
	if len(last) != 2 || last[0] != "line8" || last[1] != "line9" {
		t.Fatalf("last %v", last)
	}
}

func TestExtractReviewPhasedStageLine(t *testing.T) {
	if extractReviewPhasedStageLine("  === kp-review-phased: candidates ===  ") == "" {
		t.Fatal("expected stage")
	}
	if extractReviewPhasedStageLine("other") != "" {
		t.Fatal("expected empty")
	}
}

func TestTailForPanelKeepsLastLines(t *testing.T) {
	var lines []string
	for i := 0; i < 20; i++ {
		lines = append(lines, "line"+strconv.Itoa(i))
	}
	in := strings.Join(lines, "\n")
	out := tailForPanel(in, 5)
	got := strings.Split(out, "\n")
	if len(got) != 5 || got[0] != "line15" {
		t.Fatalf("tail %q", out)
	}
}

func TestWriteTuiRunLogPermsAndNoOverwrite(t *testing.T) {
	root := t.TempDir()
	t.Setenv("XDG_STATE_HOME", root)
	p1, err := writeTuiRunLog("test-mission", "hello\n")
	if err != nil {
		t.Fatal(err)
	}
	info, err := os.Stat(p1)
	if err != nil {
		t.Fatal(err)
	}
	if info.Mode().Perm() != 0o600 {
		t.Fatalf("file mode %o", info.Mode().Perm())
	}
	dirInfo, err := os.Stat(filepath.Dir(p1))
	if err != nil {
		t.Fatal(err)
	}
	if dirInfo.Mode().Perm() != 0o700 {
		t.Fatalf("dir mode %o", dirInfo.Mode().Perm())
	}
	if _, err := os.OpenFile(p1, os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0o600); err == nil {
		t.Fatal("expected O_EXCL failure when path already exists")
	}
}

func TestStreamedFakeChildDeliversBeforeExit(t *testing.T) {
	t.Setenv("XDG_STATE_HOME", t.TempDir())
	fakeToolsDir(t, "kp-review-phased")
	t.Setenv("KP_TUI_FAKE_STREAM", "1")
	ch := make(chan tea.Msg, 16)
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	go runReviewPhasedStreamWorker(ctx, "kp-review-phased", []string{"--repo", "a/b", "--pr", "1", "--provider", "ladder"}, "test", ch)
	var sawTick bool
	deadline := time.After(5 * time.Second)
	for {
		select {
		case <-deadline:
			t.Fatal("timeout waiting for stream")
		case msg, ok := <-ch:
			if !ok {
				return
			}
			switch msg.(type) {
			case reviewStreamTickMsg:
				sawTick = true
			case reviewStreamDoneMsg:
				if !sawTick {
					t.Fatal("done without tick")
				}
				return
			}
		}
	}
}

func TestStreamCancelKillsChild(t *testing.T) {
	if os.Getenv("KP_TUI_FAKE_TOOL") == "1" {
		t.Skip("nested fake tool")
	}
	script := filepath.Join(t.TempDir(), "slow.sh")
	if err := os.WriteFile(script, []byte("#!/bin/sh\nwhile true; do sleep 1; done\n"), 0o755); err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithCancel(context.Background())
	cmd := exec.CommandContext(ctx, script)
	cmd.SysProcAttr = &syscall.SysProcAttr{Setpgid: true}
	if err := cmd.Start(); err != nil {
		t.Fatal(err)
	}
	pgid := cmd.Process.Pid
	cancel()
	_ = syscall.Kill(-pgid, syscall.SIGTERM)
	done := make(chan error, 1)
	go func() { done <- cmd.Wait() }()
	select {
	case <-time.After(3 * time.Second):
		t.Fatal("child still running after SIGTERM")
	case err := <-done:
		if err == nil {
			t.Fatal("expected wait error")
		}
	}
}
