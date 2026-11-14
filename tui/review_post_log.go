package main

import (
	"os"
	"strings"
)

func appendFileLine(path, line string) error {
	if strings.TrimSpace(path) == "" {
		return nil
	}
	f, err := os.OpenFile(path, os.O_APPEND|os.O_WRONLY, 0o600) //#nosec G304 -- KP-derived state/output path (XDG_STATE_HOME or CLI --out); operator-private
	if err != nil {
		return err
	}
	defer f.Close()
	_, err = f.WriteString(line + "\n")
	return err
}
