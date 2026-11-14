package main

import "strings"

const strongPRFormEmptyMsg = "informe OWNER/REPO e o número do PR"

func strongPRFormError(repo, pr string) string {
	if strings.TrimSpace(repo) == "" || strings.TrimSpace(pr) == "" {
		return strongPRFormEmptyMsg
	}
	if err := checkStrongPRInput(repo, pr); err != nil {
		return err.Error()
	}
	return ""
}
