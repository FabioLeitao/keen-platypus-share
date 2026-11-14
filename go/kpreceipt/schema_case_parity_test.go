package kpreceipt

import (
	"encoding/json"
	"fmt"
	"path/filepath"
	"strings"
	"testing"
	"unicode"
)

func TestSchemaPropertyNames_rejectCaseVariants(t *testing.T) {
	dir := repoSchemasDir(t)
	schemaDoc := readSchemaDoc(t, filepath.Join(dir, "kp-run-receipt.v1.schema.json"))
	findingDoc := readSchemaDoc(t, filepath.Join(dir, "kp-finding.v1.schema.json"))
	defs := mergeSchemaDefs(schemaDoc, findingDoc)

	raw := readFile(t, testdataPath(t, "receipt_with_findings.json"))
	var golden map[string]any
	if err := json.Unmarshal(raw, &golden); err != nil {
		t.Fatal(err)
	}

	var props []schemaPropPath
	collectSchemaProperties(resolveSchemaNode(schemaDoc, defs), defs, findingDoc, "$", &props)
	if len(props) == 0 {
		t.Fatal("no schema properties collected")
	}
	for _, p := range props {
		for _, variant := range []struct {
			label string
			key   string
		}{
			{"title", caseVariantTitle(p.key)},
			{"upper", strings.ToUpper(p.key)},
		} {
			if variant.key == p.key {
				continue
			}
			t.Run(p.path+"/"+variant.label, func(t *testing.T) {
				mut := cloneJSONMap(golden)
				if err := setWrongCaseAtPath(mut, p.path, p.key, variant.key); err != nil {
					t.Skip(err.Error())
				}
				payload := mustJSON(t, mut)
				_, err := ParseRunReceipt(strings.NewReader(payload))
				if err == nil {
					assertNeverCleanCompleteVerdict(t, payload)
					t.Fatalf("expected rejection for %q as %q at %s", p.key, variant.key, p.path)
				}
			})
		}
	}
}

type schemaPropPath struct {
	path string
	key  string
}

func mergeSchemaDefs(a, b map[string]any) map[string]any {
	out := map[string]any{}
	for k, v := range asSchemaMap(a["$defs"]) {
		out[k] = v
	}
	for k, v := range asSchemaMap(b["$defs"]) {
		out[k] = v
	}
	return out
}

func asSchemaMap(v any) map[string]any {
	m, _ := v.(map[string]any)
	return m
}

func collectSchemaProperties(node map[string]any, defs map[string]any, findingRoot map[string]any, path string, out *[]schemaPropPath) {
	node = resolveSchemaNode(node, defs)
	props := asSchemaMap(node["properties"])
	for key, rawProp := range props {
		propPath := path
		if path == "$" {
			propPath = "$." + key
		} else {
			propPath = path + "." + key
		}
		*out = append(*out, schemaPropPath{path: propPath, key: key})
		prop := resolveSchemaNode(asSchemaMap(rawProp), defs)
		switch prop["type"] {
		case "object":
			collectSchemaProperties(prop, defs, findingRoot, propPath, out)
		case "array":
			items := resolveArrayItems(asSchemaMap(prop["items"]), defs, findingRoot)
			if items["type"] == "object" {
				collectSchemaProperties(items, defs, findingRoot, propPath+"[0]", out)
			}
		default:
			resolved := resolveSchemaNode(asSchemaMap(rawProp), defs)
			if resolved["type"] == "object" {
				collectSchemaProperties(resolved, defs, findingRoot, propPath, out)
			}
		}
	}
}

func resolveArrayItems(items map[string]any, defs map[string]any, findingRoot map[string]any) map[string]any {
	if ref, ok := items["$ref"].(string); ok {
		if strings.Contains(ref, "kp-finding") {
			return findingRoot
		}
		return resolveSchemaNode(items, defs)
	}
	return resolveSchemaNode(items, defs)
}

func resolveSchemaNode(node map[string]any, defs map[string]any) map[string]any {
	if node == nil {
		return map[string]any{}
	}
	if ref, ok := node["$ref"].(string); ok {
		key := strings.TrimPrefix(ref, "#/$defs/")
		if d, ok := defs[key].(map[string]any); ok {
			return d
		}
	}
	return node
}

func setWrongCaseAtPath(root map[string]any, path, canonical, wrong string) error {
	parent, err := objectParentAtPath(root, strings.TrimSuffix(path, "."+canonical))
	if err != nil {
		return err
	}
	if v, ok := parent[canonical]; ok {
		delete(parent, canonical)
		parent[wrong] = v
		return nil
	}
	parent[wrong] = map[string]any{}
	return nil
}

func objectParentAtPath(root map[string]any, path string) (map[string]any, error) {
	if path == "$" {
		return root, nil
	}
	trim := strings.TrimPrefix(path, "$.")
	if trim == "" {
		return root, nil
	}
	segments := strings.Split(trim, ".")
	cur := root
	for i, seg := range segments {
		name := seg
		if idx := strings.Index(seg, "["); idx >= 0 {
			name = seg[:idx]
		}
		isLast := i == len(segments)-1
		if idx := strings.Index(seg, "["); idx >= 0 {
			arr, ok := cur[name].([]any)
			if !ok || len(arr) == 0 {
				return nil, fmt.Errorf("golden missing array %s for %s", name, path)
			}
			next, ok := arr[0].(map[string]any)
			if !ok {
				return nil, fmt.Errorf("golden element not object at %s", path)
			}
			if isLast {
				return next, nil
			}
			cur = next
			continue
		}
		if isLast {
			m, ok := cur[name].(map[string]any)
			if !ok {
				return nil, fmt.Errorf("golden missing object %s for %s", name, path)
			}
			return m, nil
		}
		next, ok := cur[name].(map[string]any)
		if !ok {
			return nil, fmt.Errorf("golden missing segment %s for %s", name, path)
		}
		cur = next
	}
	return nil, fmt.Errorf("bad path %s", path)
}

func caseVariantTitle(s string) string {
	if s == "" {
		return s
	}
	r := []rune(s)
	r[0] = unicode.ToUpper(r[0])
	return string(r)
}
