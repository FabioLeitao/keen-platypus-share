package kpscan

import (
	"bytes"
	"context"
	"io"
	"os/exec"
	"strconv"
	"time"
)

func PrefixTimeout(argv []string, timeoutSec int) []string {
	if timeoutSec <= 0 || Which("timeout") == "" {
		return argv
	}
	return append([]string{"timeout", strconv.Itoa(timeoutSec) + "s"}, argv...)
}

func RunArgv(argv []string, timeoutSec int, stdin io.Reader) (stdout []byte, status int) {
	if len(argv) == 0 {
		return nil, 1
	}
	argv = PrefixTimeout(argv, timeoutSec)
	ctx := context.Background()
	var cancel context.CancelFunc
	if timeoutSec > 0 && Which("timeout") == "" {
		ctx, cancel = context.WithTimeout(context.Background(), time.Duration(timeoutSec)*time.Second)
		defer cancel()
	}
	cmd := exec.CommandContext(ctx, argv[0], argv[1:]...) //#nosec G204 -- generic KP exec helper; argv built by KP, not untrusted input
	if stdin != nil {
		cmd.Stdin = stdin
	}
	var out bytes.Buffer
	cmd.Stdout = &out
	cmd.Stderr = &out
	err := cmd.Run()
	status = 0
	if err != nil {
		if ee, ok := err.(*exec.ExitError); ok {
			status = ee.ExitCode()
		} else {
			status = 1
		}
	}
	return out.Bytes(), status
}
