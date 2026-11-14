package kpadapter

import (
	"bytes"
	"os/exec"
	"sync"
)

// maxToolStdoutBytes and maxToolStderrBytes cap scanner output (tests may lower these).
var maxToolStdoutBytes = 64 << 20
var maxToolStderrBytes = 1 << 20

type outputLimitState struct {
	mu  sync.Mutex
	err *outputLimitError
}

func (s *outputLimitState) markExceeded(stream string, cap int, cmd *exec.Cmd) *outputLimitError {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.err == nil {
		killCommandProcessGroup(cmd)
		s.err = &outputLimitError{stream: stream, cap: cap}
	}
	return s.err
}

type limitedWriter struct {
	buf     *bytes.Buffer
	limit   int
	stream  string
	cmd     *exec.Cmd
	state   *outputLimitState
	written int
}

func newLimitedWriter(buf *bytes.Buffer, limit int, stream string, cmd *exec.Cmd, state *outputLimitState) *limitedWriter {
	return &limitedWriter{
		buf:    buf,
		limit:  limit,
		stream: stream,
		cmd:    cmd,
		state:  state,
	}
}

func (w *limitedWriter) Write(p []byte) (int, error) {
	if w.limit <= 0 {
		return w.buf.Write(p)
	}
	remain := w.limit - w.written
	if remain <= 0 {
		return w.markExceeded(0)
	}
	if len(p) > remain {
		n, _ := w.buf.Write(p[:remain])
		w.written += n
		return w.markExceeded(n)
	}
	n, err := w.buf.Write(p)
	w.written += n
	if w.written >= w.limit {
		return w.markExceeded(n)
	}
	return n, err
}

func (w *limitedWriter) markExceeded(n int) (int, error) {
	limitErr := w.state.markExceeded(w.stream, w.limit, w.cmd)
	err := limitErr
	if n > 0 {
		return n, err
	}
	return 0, err
}

func killCommandProcessGroup(cmd *exec.Cmd) {
	if cmd == nil || cmd.Process == nil {
		return
	}
	if cmd.Cancel != nil {
		_ = cmd.Cancel()
		return
	}
	_ = cmd.Process.Kill()
}
