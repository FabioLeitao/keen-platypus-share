package kpmodule

import "fmt"

// ID names a specialized deterministic module in a code-security run (#242).
type ID string

const (
	Secrets ID = "secrets"
	SCA     ID = "sca"
	SAST    ID = "sast"
	IaC     ID = "iac"
	Privacy ID = "privacy"
	CI      ID = "ci"
	Host    ID = "host"
)

// ModuleForAdapter returns the module id for a built-in inventory adapter name.
func ModuleForAdapter(adapter string) (ID, error) {
	if mod, ok := adapterModules[adapter]; ok {
		return mod, nil
	}
	return "", fmt.Errorf("kpmodule: unknown adapter %q", adapter)
}

var adapterModules = map[string]ID{
	"gitleaks":    Secrets,
	"osv-scanner": SCA,
	"grype":       SCA,
	"govulncheck": SCA,
	"semgrep":     SAST,
	"gosec":       ID("lang.go"),
	"bandit":      ID("lang.python"),
	"ruff":        ID("lang.python"),
	"antq":        ID("lang.clojure"),
	"shellcheck":  ID("lang.shell"),
	"hadolint":    IaC,
	"kics":        IaC,
	"trivy":       IaC,
	"data-boar":   Privacy,
	"zizmor":      CI,
	"oscap":       Host,
	"lynis":       Host,
}
