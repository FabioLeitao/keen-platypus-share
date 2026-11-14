package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"

	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

type validateResult struct {
	Valid          bool   `json:"valid"`
	Verdict        string `json:"verdict"`
	NoToolFailed   bool   `json:"no_tool_failed"`
	HasFindings    bool   `json:"has_findings"`
	ActiveFindings int    `json:"active_findings"`
	TotalFindings  int    `json:"total_findings"`
}

func usage(w io.Writer) {
	fmt.Fprintln(w, "usage: kp-receipt-validate <file|->")
}

func runValidate(args []string, stdin io.Reader, stdout, stderr io.Writer) int {
	if len(args) != 1 {
		usage(stderr)
		return 2
	}
	var input io.Reader
	if args[0] == "-" {
		input = stdin
	} else {
		f, err := os.Open(args[0]) //#nosec G703 -- operator/CLI-supplied receipt path; read-only validate
		if err != nil {
			fmt.Fprintf(stderr, "kp-receipt-validate: %v\n", err)
			return 1
		}
		defer f.Close()
		input = f
	}
	receipt, err := kpreceipt.ParseRunReceipt(input)
	if err != nil {
		switch {
		case errors.Is(err, kpreceipt.ErrNewerMinor):
			fmt.Fprintf(stderr, "kp-receipt-validate: newer_minor: %v\n", err)
			return 3
		case errors.Is(err, kpreceipt.ErrUnsupportedMajor):
			fmt.Fprintf(stderr, "kp-receipt-validate: unsupported_major: %v\n", err)
			return 3
		default:
			fmt.Fprintf(stderr, "kp-receipt-validate: %v\n", err)
			return 1
		}
	}
	out := validateResult{
		Valid:          true,
		Verdict:        string(receipt.Verdict()),
		NoToolFailed:   receipt.Complete(),
		HasFindings:    receipt.HasFindings(),
		ActiveFindings: len(receipt.ActiveFindings()),
		TotalFindings:  len(receipt.Findings),
	}
	if err := json.NewEncoder(stdout).Encode(out); err != nil {
		fmt.Fprintf(stderr, "kp-receipt-validate: %v\n", err)
		return 1
	}
	return 0
}
