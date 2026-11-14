package kpprivacy

import (
	"encoding/json"
	"strings"
	"testing"
)

func TestFindingsFromL1_forbiddenScan_arrayRootNestedKey(t *testing.T) {
	raw := []byte(`[{"finding_id":"x","pattern":"P","value":"secret"}]`)
	_, err := findingsFromL1(raw, "/repo", testHeadSHA, nil)
	if err == nil || !strings.Contains(err.Error(), "forbidden") {
		t.Fatalf("err %v", err)
	}
}

func TestFindingsFromL1_forbiddenScan_objectFindingsRow(t *testing.T) {
	payload := map[string]interface{}{
		"contract_version": pinnedL1ContractVersion,
		"kind":             "metadata_manifest",
		"plane":            "L1",
		"findings": []map[string]interface{}{
			{"finding_id": "a", "pattern": "P", "sample_content": "x"},
		},
	}
	raw, _ := json.Marshal(payload)
	_, err := findingsFromL1(raw, "/repo", testHeadSHA, nil)
	if err == nil || !strings.Contains(err.Error(), "forbidden") {
		t.Fatalf("err %v", err)
	}
}

func TestFindingsFromL1_forbiddenScan_emptyObject(t *testing.T) {
	_, err := findingsFromL1([]byte(`{}`), "/repo", testHeadSHA, nil)
	if err == nil || strings.Contains(err.Error(), "forbidden") {
		t.Fatalf("err %v", err)
	}
}

func TestFindingsFromL1_forbiddenScan_invalidJSON(t *testing.T) {
	_, err := findingsFromL1([]byte(`{not json`), "/repo", testHeadSHA, nil)
	if err == nil || !strings.Contains(err.Error(), "l1 json") {
		t.Fatalf("err %v", err)
	}
}

func TestFindingsFromL1_forbiddenScan_numberRoot(t *testing.T) {
	_, err := findingsFromL1([]byte(`42`), "/repo", testHeadSHA, nil)
	if err == nil || strings.Contains(err.Error(), "forbidden") {
		t.Fatalf("err %v", err)
	}
}

func TestFindingsFromL1_forbiddenScan_stringRoot(t *testing.T) {
	_, err := findingsFromL1([]byte(`"hello"`), "/repo", testHeadSHA, nil)
	if err == nil || strings.Contains(err.Error(), "forbidden") {
		t.Fatalf("err %v", err)
	}
}
