package kpreceipt

import (
	"fmt"
	"regexp"
	"strings"
)

// toolNamePattern matches kp-run-receipt tool name grammar (schema parity-tested).
const toolNamePattern = `^[a-z0-9][a-z0-9._-]*$`

var toolNameRE = regexp.MustCompile(toolNamePattern)

func validateToolName(field, name string) error {
	if !toolNameRE.MatchString(name) {
		return fmt.Errorf("%s must match [a-z0-9][a-z0-9._-]*", field)
	}
	return nil
}

func normalizeToolNameKey(name string) string {
	return strings.ToLower(name)
}
