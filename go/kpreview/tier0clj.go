package kpreview

import (
	"bytes"
	"encoding/json"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
)

type reviewCljTier0In struct {
	ScannerText string `json:"scanner_text"`
	PRNumber    string `json:"pr_number"`
	PRRepo      string `json:"pr_repo"`
	PRTitle     string `json:"pr_title"`
	TargetPath  string `json:"target_path"`
}

type reviewCljTier0Out struct {
	EscalateLLM    bool   `json:"escalate_llm"`
	Tier0Source    string `json:"tier0_source"`
	Summary        string `json:"summary"`
	ReportMarkdown string `json:"report_markdown"`
}

// ReviewTier0StrictRequired mirrors KP_REVIEW_CLJ_REQUIRED=1.
func ReviewTier0StrictRequired() bool {
	return os.Getenv("KP_REVIEW_CLJ_REQUIRED") == "1"
}

// ResolveReviewCljTier0Bin finds kp-review-clj-tier0 under repo root.
func ResolveReviewCljTier0Bin(root string) string {
	if p, err := exec.LookPath("kp-review-clj-tier0"); err == nil {
		return p
	}
	return filepath.Join(root, "bin", "kp-review-clj-tier0")
}

// InterpretReviewCljTier0Exit maps subprocess outcome to strict-block vs LLM escalation (#213).
func InterpretReviewCljTier0Exit(runErr error, strict bool, stdout []byte) (escalateLLM, strictBlocked bool, err error) {
	escalateLLM = true
	if runErr != nil {
		if exitErr, ok := runErr.(*exec.ExitError); ok && exitErr.ExitCode() == 1 {
			msg := fmt.Errorf("kp-review-clj-tier0: tier-0 obrigatório indisponível")
			if strict {
				return true, true, msg
			}
			return true, false, msg
		}
		if strict {
			return true, true, runErr
		}
		if len(stdout) == 0 {
			return true, false, runErr
		}
	}
	var parsed reviewCljTier0Out
	if jerr := json.Unmarshal(stdout, &parsed); jerr != nil {
		if strict {
			return true, true, jerr
		}
		return true, false, jerr
	}
	return parsed.EscalateLLM, false, nil
}

// RunReviewCljTier0 invokes external tier-0 gate (#211).
func RunReviewCljTier0(root, scanner, pr, repo, title, targetPath string) (escalateLLM bool, report string, strictBlocked bool, err error) {
	escalateLLM = true
	strict := ReviewTier0StrictRequired()
	bin := ResolveReviewCljTier0Bin(root)
	in := reviewCljTier0In{
		ScannerText: scanner,
		PRNumber:    pr,
		PRRepo:      repo,
		PRTitle:     title,
		TargetPath:  targetPath,
	}
	body, err := json.Marshal(in)
	if err != nil {
		if strict {
			return true, "", true, err
		}
		return true, "", false, err
	}
	cmd := exec.Command(bin) //#nosec G204 -- bin is a KP-resolved tool path; argv built by KP, not from untrusted input
	cmd.Stdin = bytes.NewReader(body)
	var outBuf, errBuf bytes.Buffer
	cmd.Stdout = &outBuf
	cmd.Stderr = &errBuf
	runErr := cmd.Run()
	if errBuf.Len() > 0 {
		fmt.Fprint(os.Stderr, errBuf.String())
	}
	escalateLLM, strictBlocked, ierr := InterpretReviewCljTier0Exit(runErr, strict, outBuf.Bytes())
	if strictBlocked {
		return escalateLLM, "", true, ierr
	}
	if ierr != nil && outBuf.Len() == 0 {
		return escalateLLM, "", false, ierr
	}
	var parsed reviewCljTier0Out
	if jerr := json.Unmarshal(outBuf.Bytes(), &parsed); jerr != nil {
		if strict {
			return true, "", true, jerr
		}
		return true, "", false, jerr
	}
	return parsed.EscalateLLM, parsed.ReportMarkdown, false, nil
}

// PRChangedTargetPath joins gh pr files listing for manifest target_path.
func PRChangedTargetPath(files []ChangedFile) string {
	var parts []string
	for _, f := range files {
		if ChangedFileRemoved(f) || strings.TrimSpace(f.Filename) == "" {
			continue
		}
		parts = append(parts, f.Filename)
	}
	return strings.Join(parts, " ")
}
