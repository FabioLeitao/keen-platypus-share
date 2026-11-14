package kpreceipt

import (
	"bytes"
	"encoding/json"
	"fmt"
)

// receiptRequiredKeys mirrors kp-run-receipt.v1.schema.json root "required" (parity-tested).
var receiptRequiredKeys = []string{
	"schema_version",
	"repo",
	"mission",
	"base_sha",
	"head_sha",
	"scope",
	"tools",
	"egress",
	"instructions_digest",
	"timings",
	"findings",
}

var toolRecordRequiredKeys = []string{"name", "version", "coverage"}

var egressRecordRequiredKeys = []string{"state"}

var timingsRequiredKeys = []string{"started_at", "finished_at"}

var harnessRecordRequiredKeys = []string{"name", "version", "mode", "profile"}

var findingRequiredKeys = []string{
	"rule_id",
	"tool",
	"location",
	"tool_severity",
	"candidate_state",
}

var locationRequiredKeys = []string{"path", "start_line", "end_line", "snapshot_sha"}

var claimsDroppedRequiredKeys = []string{"count", "reasons_digest"}

func checkRequiredReceiptFields(data []byte) error {
	var root map[string]json.RawMessage
	if err := json.Unmarshal(data, &root); err != nil {
		return fmt.Errorf("required fields: %w", err)
	}
	if err := requireKeysOnObject(root, receiptRequiredKeys, "$"); err != nil {
		return err
	}
	for _, k := range []string{"harness", "claims_dropped", "usage", "model"} {
		if raw, ok := root[k]; ok && isJSONNull(raw) {
			return fmt.Errorf("$.%s must not be null", k)
		}
	}
	toolsRaw, err := requireJSONArray(root, "tools", "$.tools")
	if err != nil {
		return err
	}
	if len(toolsRaw) == 0 {
		return fmt.Errorf("$.tools must contain at least one tool")
	}
	for i, toolRaw := range toolsRaw {
		tool, err := requireJSONObject(toolRaw, fmt.Sprintf("$.tools[%d]", i))
		if err != nil {
			return err
		}
		if err := requireKeysOnObject(tool, toolRecordRequiredKeys, fmt.Sprintf("$.tools[%d]", i)); err != nil {
			return err
		}
	}
	findingsRaw, err := requireJSONArray(root, "findings", "$.findings")
	if err != nil {
		return err
	}
	for i, findingRaw := range findingsRaw {
		finding, err := requireJSONObject(findingRaw, fmt.Sprintf("$.findings[%d]", i))
		if err != nil {
			return err
		}
		if err := requireKeysOnObject(finding, findingRequiredKeys, fmt.Sprintf("$.findings[%d]", i)); err != nil {
			return err
		}
		locRaw, err := requireObjectKey(finding, "location", fmt.Sprintf("$.findings[%d]", i))
		if err != nil {
			return err
		}
		loc, err := requireJSONObject(locRaw, fmt.Sprintf("$.findings[%d].location", i))
		if err != nil {
			return err
		}
		if err := requireKeysOnObject(loc, locationRequiredKeys, fmt.Sprintf("$.findings[%d].location", i)); err != nil {
			return err
		}
	}
	egressRaw, err := requireObjectKey(root, "egress", "$")
	if err != nil {
		return err
	}
	egress, err := requireJSONObject(egressRaw, "$.egress")
	if err != nil {
		return err
	}
	if err := requireKeysOnObject(egress, egressRecordRequiredKeys, "$.egress"); err != nil {
		return err
	}
	if err := checkEgressConditionalRequired(egress); err != nil {
		return err
	}
	timingsRaw, err := requireObjectKey(root, "timings", "$")
	if err != nil {
		return err
	}
	timings, err := requireJSONObject(timingsRaw, "$.timings")
	if err != nil {
		return err
	}
	if err := requireKeysOnObject(timings, timingsRequiredKeys, "$.timings"); err != nil {
		return err
	}
	if raw, ok := root["harness"]; ok && !isJSONNull(raw) {
		harness, err := requireJSONObject(raw, "$.harness")
		if err != nil {
			return err
		}
		if err := requireKeysOnObject(harness, harnessRecordRequiredKeys, "$.harness"); err != nil {
			return err
		}
	}
	if raw, ok := root["claims_dropped"]; ok && !isJSONNull(raw) {
		cd, err := requireJSONObject(raw, "$.claims_dropped")
		if err != nil {
			return err
		}
		if err := requireKeysOnObject(cd, claimsDroppedRequiredKeys, "$.claims_dropped"); err != nil {
			return err
		}
	}
	return nil
}

func checkEgressConditionalRequired(egress map[string]json.RawMessage) error {
	stateRaw, ok := egress["state"]
	if !ok || isJSONNull(stateRaw) {
		return nil
	}
	var state string
	if err := json.Unmarshal(stateRaw, &state); err != nil {
		return fmt.Errorf("$.egress.state: %w", err)
	}
	if state != string(EgressExternalOptIn) {
		return nil
	}
	for _, k := range []string{"provider", "model", "tier"} {
		raw, ok := egress[k]
		if !ok {
			return fmt.Errorf("$.egress.%s is required when state is external_opt_in", k)
		}
		if isJSONNull(raw) {
			return fmt.Errorf("$.egress.%s must not be null when state is external_opt_in", k)
		}
	}
	return nil
}

func requireKeysOnObject(obj map[string]json.RawMessage, keys []string, path string) error {
	for _, k := range keys {
		raw, ok := obj[k]
		if !ok {
			return fmt.Errorf("%s.%s is required", path, k)
		}
		if isJSONNull(raw) {
			return fmt.Errorf("%s.%s must not be null", path, k)
		}
	}
	return nil
}

func requireObjectKey(obj map[string]json.RawMessage, key, path string) (json.RawMessage, error) {
	raw, ok := obj[key]
	if !ok {
		return nil, fmt.Errorf("%s.%s is required", path, key)
	}
	if isJSONNull(raw) {
		return nil, fmt.Errorf("%s.%s must not be null", path, key)
	}
	return raw, nil
}

func requireJSONObject(raw json.RawMessage, path string) (map[string]json.RawMessage, error) {
	if isJSONNull(raw) {
		return nil, fmt.Errorf("%s must be a JSON object, not null", path)
	}
	trim := bytes.TrimSpace(raw)
	if len(trim) == 0 || trim[0] != '{' {
		return nil, fmt.Errorf("%s must be a JSON object", path)
	}
	var obj map[string]json.RawMessage
	if err := json.Unmarshal(raw, &obj); err != nil {
		return nil, fmt.Errorf("%s: %w", path, err)
	}
	return obj, nil
}

func requireJSONArray(obj map[string]json.RawMessage, key, path string) ([]json.RawMessage, error) {
	raw, err := requireObjectKey(obj, key, path)
	if err != nil {
		return nil, err
	}
	trim := bytes.TrimSpace(raw)
	if len(trim) == 0 || trim[0] != '[' {
		return nil, fmt.Errorf("%s must be a JSON array", path)
	}
	var elems []json.RawMessage
	if err := json.Unmarshal(raw, &elems); err != nil {
		return nil, fmt.Errorf("%s: %w", path, err)
	}
	return elems, nil
}

func isJSONNull(raw json.RawMessage) bool {
	return bytes.Equal(bytes.TrimSpace(raw), []byte("null"))
}
