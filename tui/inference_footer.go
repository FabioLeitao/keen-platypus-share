package main

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"os/exec"
	"path/filepath"
	"strings"
	"time"

	tea "github.com/charmbracelet/bubbletea"
)

const inferenceFooterProbeTimeout = 3 * time.Second

type inferenceFooterMsg struct {
	line string
	err  error
}

type inferenceFacts struct {
	Reachable    json.RawMessage `json:"reachable"`
	SlotsBusy    json.RawMessage `json:"slots_busy"`
	SlotsTotal   json.RawMessage `json:"slots_total"`
	NumCtxLoaded json.RawMessage `json:"num_ctx_loaded"`
}

// formatInferenceFacts renders reachable, slots_busy/slots_total, and
// num_ctx_loaded. A missing or JSON null field prints as null. raw is either
// the kp-health document (object key "inference") or the inference object itself.
func formatInferenceFacts(raw []byte) (string, error) {
	facts, err := decodeInferenceFacts(raw)
	if err != nil {
		return "", err
	}
	reachable, err := formatInferenceScalar(facts.Reachable, true)
	if err != nil {
		return "", err
	}
	busy, err := formatInferenceScalar(facts.SlotsBusy, false)
	if err != nil {
		return "", err
	}
	total, err := formatInferenceScalar(facts.SlotsTotal, false)
	if err != nil {
		return "", err
	}
	numCtx, err := formatInferenceScalar(facts.NumCtxLoaded, false)
	if err != nil {
		return "", err
	}
	return "substrato reachable=" + reachable + " slots=" + busy + "/" + total + " num_ctx=" + numCtx, nil
}

func decodeInferenceFacts(raw []byte) (inferenceFacts, error) {
	raw = bytes.TrimSpace(raw)
	var envelope struct {
		Inference json.RawMessage `json:"inference"`
		Reachable json.RawMessage `json:"reachable"`
	}
	if err := json.Unmarshal(raw, &envelope); err != nil {
		return inferenceFacts{}, err
	}
	body := raw
	if len(bytes.TrimSpace(envelope.Inference)) > 0 && string(bytes.TrimSpace(envelope.Inference)) != "null" {
		body = envelope.Inference
	} else if len(bytes.TrimSpace(envelope.Reachable)) == 0 {
		return inferenceFacts{}, fmt.Errorf("inference facts missing")
	}
	var facts inferenceFacts
	if err := json.Unmarshal(body, &facts); err != nil {
		return inferenceFacts{}, err
	}
	return facts, nil
}

func formatInferenceScalar(raw json.RawMessage, asBool bool) (string, error) {
	s := strings.TrimSpace(string(raw))
	if s == "" || s == "null" {
		return "null", nil
	}
	if asBool {
		var b bool
		if err := json.Unmarshal(raw, &b); err != nil {
			return "", err
		}
		if b {
			return "true", nil
		}
		return "false", nil
	}
	var n json.Number
	if err := json.Unmarshal(raw, &n); err != nil {
		return "", err
	}
	return n.String(), nil
}

// probeInferenceFooter reads kp-health --json and stops. It does not start a
// model session and it does not stop one.
func probeInferenceFooter() tea.Msg {
	binDir, err := kpBinDir()
	if err != nil {
		return inferenceFooterMsg{err: err}
	}
	ctx, cancel := context.WithTimeout(context.Background(), inferenceFooterProbeTimeout)
	defer cancel()
	cmd := exec.CommandContext(ctx, filepath.Join(binDir, "kp-health"), "--json") //#nosec G204 -- bin is the KP-resolved kp-health path; argv is fixed
	out, runErr := cmd.Output()
	if len(bytes.TrimSpace(out)) == 0 {
		if runErr == nil {
			runErr = fmt.Errorf("kp-health produced no stdout")
		}
		return inferenceFooterMsg{err: runErr}
	}
	line, err := formatInferenceFacts(out)
	if err != nil {
		return inferenceFooterMsg{err: err}
	}
	return inferenceFooterMsg{line: line}
}
