package main

import (
	"fmt"
	"os"
	"strings"
	"unicode"
)

// ReviewPhasedLadderDisplay describes KP_REVIEW_LADDER_PROFILES for the operator.
func ReviewPhasedLadderDisplay() string {
	v := strings.TrimSpace(os.Getenv("KP_REVIEW_LADDER_PROFILES"))
	if v == "" {
		return "(vazio = perfil ativo do harness)"
	}
	return v
}

// BuildReviewPhasedPRArgv builds argv for kp-review-phased --pr (provider ladder, optional external tier).
func BuildReviewPhasedPRArgv(repo, pr string, allowExternal bool) ([]string, error) {
	if err := checkStrongPRInput(repo, pr); err != nil {
		return nil, err
	}
	args := []string{"--repo", repo, "--pr", pr, "--provider", "ladder"}
	if allowExternal {
		args = append(args, "--allow-external-tier")
	}
	return args, nil
}

// BuildReviewPhasedBaseArgv builds argv for kp-review-phased --base in the current worktree.
func BuildReviewPhasedBaseArgv(ref string, allowExternal bool) ([]string, error) {
	if err := checkGitRefShape(ref); err != nil {
		return nil, err
	}
	args := []string{"--base", ref, "--provider", "ladder"}
	if allowExternal {
		args = append(args, "--allow-external-tier")
	}
	return args, nil
}

func checkGitRefShape(ref string) error {
	ref = strings.TrimSpace(ref)
	if ref == "" {
		return fmt.Errorf("informe uma ref git (ex.: origin/main)")
	}
	if strings.HasPrefix(ref, "-") {
		return fmt.Errorf("ref inválida: não pode começar com '-'")
	}
	if strings.Contains(ref, " ") || strings.Contains(ref, "..") {
		return fmt.Errorf("ref inválida: %q", ref)
	}
	if strings.ContainsFunc(ref, unicode.IsControl) {
		return fmt.Errorf("ref inválida: caracteres de controle")
	}
	return nil
}

func externalTierLabel(allow bool) string {
	if allow {
		return "SIM (--allow-external-tier)"
	}
	return "NÃO"
}
