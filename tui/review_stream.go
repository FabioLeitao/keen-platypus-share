package main

import (
	"bufio"
	"context"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync"
	"syscall"
	"time"

	tea "github.com/charmbracelet/bubbletea"
)

const (
	reviewRingMaxLines   = 200
	reviewPanelTailLines = 12
	reviewKillGrace      = 5 * time.Second
)

// lineRing keeps the last max lines of streamed tool output.
type lineRing struct {
	max   int
	lines []string
}

func newLineRing(max int) *lineRing {
	return &lineRing{max: max, lines: make([]string, 0, max)}
}

func (r *lineRing) AddLine(line string) {
	r.lines = append(r.lines, line)
	if len(r.lines) > r.max {
		r.lines = r.lines[len(r.lines)-r.max:]
	}
}

func (r *lineRing) Last(n int) []string {
	if n <= 0 || len(r.lines) == 0 {
		return nil
	}
	if len(r.lines) <= n {
		return append([]string(nil), r.lines...)
	}
	return append([]string(nil), r.lines[len(r.lines)-n:]...)
}

func (r *lineRing) AllJoined() string {
	return strings.Join(r.lines, "\n")
}

func (r *lineRing) TotalLines() int {
	return len(r.lines)
}

// extractReviewPhasedStageLine returns a "=== kp-review-phased: ..." header line.
func extractReviewPhasedStageLine(line string) string {
	trim := strings.TrimSpace(line)
	if strings.HasPrefix(trim, "=== kp-review-phased:") {
		return trim
	}
	return ""
}

func tailForPanel(s string, maxLines int) string {
	lines := strings.Split(strings.TrimRight(s, "\n"), "\n")
	if len(lines) == 0 {
		return ""
	}
	if len(lines) <= maxLines {
		return strings.Join(lines, "\n")
	}
	return strings.Join(lines[len(lines)-maxLines:], "\n")
}

func panelTailWithHeader(exitCode int, totalLines int, body string, maxLines int) string {
	header := fmt.Sprintf("--- saída (exit %d) ---", exitCode)
	tail := tailForPanel(body, maxLines)
	footer := fmt.Sprintf("%d linhas no total", totalLines)
	return header + "\n" + tail + "\n\n" + footer
}

type liveTuiRunLog struct {
	path string
	f    *os.File
}

func createLiveTuiRunLog(mission string) (*liveTuiRunLog, error) {
	state := os.Getenv("XDG_STATE_HOME")
	if strings.TrimSpace(state) == "" {
		home, err := os.UserHomeDir()
		if err != nil {
			return nil, err
		}
		state = filepath.Join(home, ".local", "state")
	}
	dir := filepath.Join(state, "kp", "tui-runs")
	if err := os.MkdirAll(dir, 0o700); err != nil { //#nosec G703 -- KP-derived state/output path (XDG_STATE_HOME or CLI --out); operator-private
		return nil, err
	}
	slug := strings.NewReplacer("/", "-", " ", "_", "#", "-").Replace(mission)
	name := fmt.Sprintf("%s-%s.log", slug, time.Now().UTC().Format("20060102T150405Z"))
	path := filepath.Join(dir, name)
	f, err := os.OpenFile(path, os.O_CREATE|os.O_EXCL|os.O_WRONLY|os.O_APPEND, 0o600) //#nosec G304,G703 -- KP-derived state/output path (XDG_STATE_HOME or CLI --out); operator-private
	if err != nil {
		return nil, err
	}
	return &liveTuiRunLog{path: path, f: f}, nil
}

func (l *liveTuiRunLog) AppendLine(line string) error {
	if l == nil || l.f == nil {
		return nil
	}
	_, err := io.WriteString(l.f, line+"\n")
	return err
}

func (l *liveTuiRunLog) Close() error {
	if l == nil || l.f == nil {
		return nil
	}
	err := l.f.Close()
	l.f = nil
	return err
}

func (l *liveTuiRunLog) Path() string {
	if l == nil {
		return ""
	}
	return l.path
}

// writeTuiRunLog stores full output (0700 dir, 0600 file, O_EXCL).
func writeTuiRunLog(mission string, content string) (string, error) {
	state := os.Getenv("XDG_STATE_HOME")
	if strings.TrimSpace(state) == "" {
		home, err := os.UserHomeDir()
		if err != nil {
			return "", err
		}
		state = filepath.Join(home, ".local", "state")
	}
	dir := filepath.Join(state, "kp", "tui-runs")
	if err := os.MkdirAll(dir, 0o700); err != nil { //#nosec G703 -- KP-derived state/output path (XDG_STATE_HOME or CLI --out); operator-private
		return "", err
	}
	slug := strings.NewReplacer("/", "-", " ", "_", "#", "-").Replace(mission)
	name := fmt.Sprintf("%s-%s.log", slug, time.Now().UTC().Format("20060102T150405Z"))
	path := filepath.Join(dir, name)
	f, err := os.OpenFile(path, os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0o600) //#nosec G304,G703 -- KP-derived state/output path (XDG_STATE_HOME or CLI --out); operator-private
	if err != nil {
		return "", err
	}
	if _, err := io.Copy(f, strings.NewReader(content)); err != nil {
		_ = f.Close() // já retornando erro do io.Copy; fecha best-effort
		return "", err
	}
	if err := f.Close(); err != nil {
		return "", err
	}
	return path, nil
}

type reviewStreamTickMsg struct {
	elapsed   time.Duration
	stageLine string
	tail      []string
	running   bool
	progress  phasedProgress
	logPath   string
}

type reviewStreamDoneMsg struct {
	output     string
	err        error
	exitCode   int
	logPath    string
	totalLines int
}

type reviewStreamHandle struct {
	cancel context.CancelFunc
}

func (h *reviewStreamHandle) Cancel() {
	if h != nil && h.cancel != nil {
		h.cancel()
	}
}

func startReviewPhasedStream(tool string, toolArgs []string, mission string) (tea.Cmd, *reviewStreamHandle, chan tea.Msg) {
	ctx, cancel := context.WithCancel(context.Background())
	ch := make(chan tea.Msg, 32)
	h := &reviewStreamHandle{cancel: cancel}
	go runReviewPhasedStreamWorker(ctx, tool, toolArgs, mission, ch)
	return listenReviewStream(ch), h, ch
}

func listenReviewStream(ch chan tea.Msg) tea.Cmd {
	return func() tea.Msg {
		msg, ok := <-ch
		if !ok {
			return reviewStreamDoneMsg{err: fmt.Errorf("stream encerrado inesperadamente"), exitCode: 1}
		}
		return msg
	}
}

func runReviewPhasedStreamWorker(ctx context.Context, tool string, toolArgs []string, mission string, ch chan tea.Msg) {
	defer close(ch)

	cmd, err := resolveKpToolContext(ctx, tool, toolArgs...)
	if err != nil {
		ch <- reviewStreamDoneMsg{err: err, exitCode: 1}
		return
	}
	cmd.SysProcAttr = &syscall.SysProcAttr{Setpgid: true}

	stdout, err := cmd.StdoutPipe()
	if err != nil {
		ch <- reviewStreamDoneMsg{err: err, exitCode: 1}
		return
	}
	stderr, err := cmd.StderrPipe()
	if err != nil {
		ch <- reviewStreamDoneMsg{err: err, exitCode: 1}
		return
	}
	if err := cmd.Start(); err != nil {
		ch <- reviewStreamDoneMsg{err: err, exitCode: 1}
		return
	}
	pgid := cmd.Process.Pid
	started := time.Now()
	ring := newLineRing(reviewRingMaxLines)
	var stageLine string
	var progress phasedProgress = newPhasedProgress()
	var mu sync.Mutex
	liveLog, logErr := createLiveTuiRunLog(mission)
	if logErr != nil {
		liveLog = nil
	}
	logPath := ""
	if liveLog != nil {
		logPath = liveLog.Path()
	}

	pushTick := func(running bool) {
		mu.Lock()
		elapsed := time.Since(started)
		st := stageLine
		tail := ring.Last(reviewPanelTailLines)
		prog := progress
		lp := logPath
		mu.Unlock()
		ch <- reviewStreamTickMsg{elapsed: elapsed, stageLine: st, tail: tail, running: running, progress: prog, logPath: lp}
	}

	killProcessGroup := func() {
		_ = syscall.Kill(-pgid, syscall.SIGTERM)
		time.AfterFunc(reviewKillGrace, func() {
			_ = syscall.Kill(-pgid, syscall.SIGKILL)
		})
	}

	go func() {
		<-ctx.Done()
		killProcessGroup()
	}()

	scan := func(r io.Reader) {
		sc := bufio.NewScanner(r)
		sc.Buffer(make([]byte, 0, 64*1024), 1024*1024)
		for sc.Scan() {
			line := stripANSI(sc.Text())
			mu.Lock()
			ring.AddLine(line)
			if s := extractReviewPhasedStageLine(line); s != "" {
				stageLine = s
			}
			progress.ingestLine(line)
			mu.Unlock()
			if liveLog != nil {
				_ = liveLog.AppendLine(line)
			}
			pushTick(true)
		}
	}
	var wg sync.WaitGroup
	wg.Add(2)
	go func() { defer wg.Done(); scan(stdout) }()
	go func() { defer wg.Done(); scan(stderr) }()

	ticker := time.NewTicker(time.Second)
	defer ticker.Stop()

	waitDone := make(chan error, 1)
	go func() { waitDone <- cmd.Wait() }()

	for {
		select {
		case <-ctx.Done():
			killProcessGroup()
			wg.Wait()
			return
		case <-ticker.C:
			pushTick(true)
		case waitErr := <-waitDone:
			wg.Wait()
			mu.Lock()
			full := ring.AllJoined()
			total := ring.TotalLines()
			mu.Unlock()
			exitCode := 0
			var wrapErr error
			if waitErr != nil {
				if ee, ok := waitErr.(*exec.ExitError); ok {
					exitCode = ee.ExitCode()
				} else {
					exitCode = 1
				}
				wrapErr = fmt.Errorf("%s: %w — %s", tool, waitErr, strings.TrimSpace(full))
			}
			if liveLog != nil {
				_ = liveLog.Close()
			} else {
				logPath, _ = writeTuiRunLog(mission, full)
			}
			ch <- reviewStreamDoneMsg{
				output:     full,
				err:        wrapErr,
				exitCode:   exitCode,
				logPath:    logPath,
				totalLines: total,
			}
			return
		}
	}
}
