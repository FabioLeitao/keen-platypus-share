package kpreceipt

import (
	"encoding/json"
	"path/filepath"
	"strings"
	"testing"
)

func TestSchemaOptionalObjects_rejectNullInGo(t *testing.T) {
	dir := repoSchemasDir(t)
	schemaDoc := readSchemaDoc(t, filepath.Join(dir, "kp-run-receipt.v1.schema.json"))
	rootProps := asSchemaMap(schemaDoc["properties"])
	required := schemaRequiredSet(schemaDoc)

	raw := readFile(t, testdataPath(t, "receipt_identity_1_1.json"))
	var golden map[string]any
	if err := json.Unmarshal(raw, &golden); err != nil {
		t.Fatal(err)
	}

	for key, rawProp := range rootProps {
		if required[key] {
			continue
		}
		prop := asSchemaMap(rawProp)
		if prop["type"] != "object" {
			continue
		}
		t.Run(key, func(t *testing.T) {
			mut := cloneJSONMap(golden)
			mut[key] = nil
			_, err := ParseRunReceipt(strings.NewReader(mustJSON(t, mut)))
			if err == nil {
				t.Fatal("expected null rejection")
			}
		})
	}
}

func schemaRequiredSet(doc map[string]any) map[string]bool {
	out := make(map[string]bool)
	raw, _ := doc["required"].([]any)
	for _, v := range raw {
		if s, ok := v.(string); ok {
			out[s] = true
		}
	}
	return out
}
