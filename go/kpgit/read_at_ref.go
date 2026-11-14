package kpgit

import (
	"bytes"
	"errors"
	"fmt"
	"io"
	"os"
	"os/exec"
	"strconv"
	"strings"

	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

// MaxReadBytes is the cap for ReadFileAtRef blob reads.
const MaxReadBytes = 1 << 20 // 1 MiB

// ReadFileAtRef reads a single repo-relative path from git at ref (argv-only git cat-file).
// Missing paths return os.ErrNotExist.
func ReadFileAtRef(repoRoot, ref, repoRelPath string) ([]byte, error) {
	repoRoot = strings.TrimSpace(repoRoot)
	ref = strings.TrimSpace(ref)
	repoRelPath = strings.Trim(strings.TrimSpace(repoRelPath), "/")
	if repoRoot == "" || ref == "" || repoRelPath == "" {
		return nil, fmt.Errorf("kpgit: read at ref: missing repo, ref, or path")
	}
	if err := kpreceipt.ValidateRepoRelativeLocationPath(repoRelPath); err != nil {
		return nil, fmt.Errorf("kpgit: invalid path: %w", err)
	}
	if err := validateGitRef(ref); err != nil {
		return nil, fmt.Errorf("kpgit: invalid ref: %w", err)
	}
	if _, err := gitRevParseCommit(repoRoot, ref); err != nil {
		return nil, err
	}
	if err := runGitCatFileExists(repoRoot, ref, repoRelPath); err != nil {
		return nil, err
	}
	size, err := gitCatFileSize(repoRoot, ref, repoRelPath)
	if err != nil {
		return nil, err
	}
	if size > MaxReadBytes {
		return nil, fmt.Errorf("kpgit: %s at %s exceeds %d bytes", repoRelPath, ref, MaxReadBytes)
	}
	oid, err := gitRevParseObject(repoRoot, ref, repoRelPath)
	if err != nil {
		return nil, err
	}
	data, err := readGitBlob(repoRoot, oid, MaxReadBytes)
	if err != nil {
		return nil, err
	}
	return data, nil
}

func gitCatFileSize(repoRoot, ref, repoRelPath string) (int64, error) {
	spec := ref + ":" + repoRelPath
	out, err := runGit(repoRoot, "cat-file", "-s", "--end-of-options", spec)
	if err != nil {
		if gitExitedNonZero(err) {
			return 0, os.ErrNotExist
		}
		return 0, err
	}
	size, err := strconv.ParseInt(strings.TrimSpace(string(out)), 10, 64)
	if err != nil {
		return 0, fmt.Errorf("kpgit: git cat-file -s %s: invalid size %q", spec, out)
	}
	return size, nil
}

func gitRevParseObject(repoRoot, ref, repoRelPath string) (string, error) {
	spec := ref + ":" + repoRelPath
	out, err := runGit(repoRoot, "rev-parse", "--verify", "--quiet", "--end-of-options", spec)
	if err != nil {
		if gitExitedNonZero(err) {
			return "", os.ErrNotExist
		}
		return "", fmt.Errorf("kpgit: git rev-parse %s: %w", spec, err)
	}
	return strings.TrimSpace(string(out)), nil
}

func readGitBlob(repoRoot, oid string, capBytes int) ([]byte, error) {
	bin, err := TrustedTool(repoRoot, "git")
	if err != nil {
		return nil, err
	}
	cmd := exec.Command(bin, "-c", "core.fsmonitor=false", "-C", repoRoot, "cat-file", "blob", oid) //#nosec G204 -- git path is TrustedTool, resolved outside the target
	cmd.Env = gitSubprocessEnv()
	stdout, err := cmd.StdoutPipe()
	if err != nil {
		return nil, err
	}
	var stderr bytes.Buffer
	cmd.Stderr = &stderr
	if err := cmd.Start(); err != nil {
		return nil, err
	}
	limited := io.LimitReader(stdout, int64(capBytes)+1)
	data, readErr := io.ReadAll(limited)
	waitErr := cmd.Wait()
	if readErr != nil {
		return nil, readErr
	}
	if len(data) > capBytes {
		return nil, fmt.Errorf("kpgit: blob %s exceeds %d bytes", oid, capBytes)
	}
	if waitErr != nil {
		var ee *exec.ExitError
		if errors.As(waitErr, &ee) {
			return data, ee
		}
		msg := strings.TrimSpace(stderr.String())
		if msg == "" {
			msg = waitErr.Error()
		}
		return data, fmt.Errorf("git cat-file blob %s: %s", oid, msg)
	}
	return data, nil
}
