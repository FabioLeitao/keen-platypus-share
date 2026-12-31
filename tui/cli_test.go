package main

import (
	"bytes"
	"errors"
	"strings"
	"testing"
)

func TestCLIHelpDoesNotOpenTheInterface(t *testing.T) {
	for _, flag := range []string{"--help", "-h"} {
		var errOut bytes.Buffer
		opened := false
		code := runCLI([]string{flag}, &errOut, func() error { opened = true; return nil })
		if code != 0 || opened || !strings.Contains(errOut.String(), "uso: kp-tui") {
			t.Errorf("%s: code=%d opened=%v err=%q", flag, code, opened, errOut.String())
		}
	}
}

func TestCLIFailureExitsNonZeroOnStderr(t *testing.T) {
	var errOut bytes.Buffer
	code := runCLI(nil, &errOut, func() error { return errors.New("sem terminal") })
	if code != 1 || !strings.Contains(errOut.String(), "sem terminal") {
		t.Errorf("code=%d err=%q", code, errOut.String())
	}
}

func TestCLIRefusesUnknownArguments(t *testing.T) {
	for _, args := range [][]string{{"--bogus"}, {"alvo"}, {"--help", "extra"}} {
		var errOut bytes.Buffer
		opened := false
		code := runCLI(args, &errOut, func() error { opened = true; return nil })
		if code != 2 || opened || !strings.Contains(errOut.String(), "uso: kp-tui") {
			t.Errorf("%v: code=%d opened=%v err=%q", args, code, opened, errOut.String())
		}
	}
}
