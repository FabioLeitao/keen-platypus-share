package kpfinding

import (
	"encoding/json"
	"fmt"
	"os"
	"regexp"
	"strings"
)

// Validate checks one finding JSON document against schemas/kp-finding.v1.schema.json.
// Moved from finding_normalize.go so kp-striker and kp-stage4 share one walker.
// It resolves local $ref and enforces required, additionalProperties, enum, pattern,
// and length. It does not add fields to that schema.
func Validate(doc []byte, schemaPath string) error {
	// schemaPath is the fixed repo-relative schema file; it never comes from outside.
	raw, err := os.ReadFile(schemaPath) //#nosec G304
	if err != nil {
		return err
	}
	var schema map[string]any
	if err := json.Unmarshal(raw, &schema); err != nil {
		return fmt.Errorf("schema: %w", err)
	}
	var docv any
	if err := json.Unmarshal(doc, &docv); err != nil {
		return fmt.Errorf("finding json: %w", err)
	}
	return checkSchema(docv, schema, schema)
}

func checkSchema(v any, schema, root map[string]any) error {
	if ref, ok := schema["$ref"].(string); ok {
		target, err := resolveRef(root, ref)
		if err != nil {
			return err
		}
		return checkSchema(v, target, root)
	}
	switch schema["type"] {
	case "object":
		obj, ok := v.(map[string]any)
		if !ok {
			return fmt.Errorf("expected object")
		}
		props, _ := schema["properties"].(map[string]any)
		if schema["additionalProperties"] == false {
			for k := range obj {
				if _, known := props[k]; !known {
					return fmt.Errorf("unexpected field %q", k)
				}
			}
		}
		if req, ok := schema["required"].([]any); ok {
			for _, item := range req {
				key, _ := item.(string)
				if _, present := obj[key]; !present {
					return fmt.Errorf("missing %q", key)
				}
			}
		}
		for k, val := range obj {
			sub, ok := props[k].(map[string]any)
			if !ok {
				continue
			}
			if err := checkSchema(val, sub, root); err != nil {
				return fmt.Errorf("%s: %w", k, err)
			}
		}
	case "string":
		s, ok := v.(string)
		if !ok {
			return fmt.Errorf("expected string")
		}
		if min, ok := num(schema["minLength"]); ok && len(s) < min {
			return fmt.Errorf("shorter than minLength")
		}
		if max, ok := num(schema["maxLength"]); ok && len(s) > max {
			return fmt.Errorf("longer than maxLength")
		}
		if pat, ok := schema["pattern"].(string); ok {
			if err := matchSchemaPattern(s, pat); err != nil {
				return err
			}
		}
		if enum, ok := schema["enum"].([]any); ok {
			found := false
			for _, item := range enum {
				if item == s {
					found = true
					break
				}
			}
			if !found {
				return fmt.Errorf("value %q not in enum", s)
			}
		}
	case "integer":
		n, ok := v.(float64)
		if !ok || n != float64(int(n)) {
			return fmt.Errorf("expected integer")
		}
		if min, ok := num(schema["minimum"]); ok && int(n) < min {
			return fmt.Errorf("below minimum")
		}
	default:
		if schema["type"] != nil {
			return fmt.Errorf("unsupported schema type %v", schema["type"])
		}
	}
	return nil
}

// locationPathPattern is the location.path pattern in kp-finding.v1.
// Go's regexp is RE2 and cannot compile its lookaheads. The validator
// reads the pattern from the schema file and accepts it only when the
// text still matches this constant, then applies the same constraints.
const locationPathPattern = `^(?!/)(?!.*/$)(?!.*//)(?!.*\\)(?![A-Za-z]:/)(?!(.*/)?\.\.(/|$))(?!.*/\.(/|$))([^/]+)(/[^/]+)*$`

func matchSchemaPattern(value, pattern string) error {
	re, err := regexp.Compile(pattern)
	if err == nil {
		if !re.MatchString(value) {
			return fmt.Errorf("value %q does not match pattern", value)
		}
		return nil
	}
	if pattern != locationPathPattern {
		return fmt.Errorf("schema pattern is not RE2 and is not the known location.path pattern: %w", err)
	}
	if strings.HasPrefix(value, "/") || strings.HasSuffix(value, "/") {
		return fmt.Errorf("value %q does not match location.path", value)
	}
	if strings.Contains(value, "//") || strings.Contains(value, "\\") {
		return fmt.Errorf("value %q does not match location.path", value)
	}
	if len(value) >= 2 && value[1] == ':' && ((value[0] >= 'A' && value[0] <= 'Z') || (value[0] >= 'a' && value[0] <= 'z')) {
		return fmt.Errorf("value %q does not match location.path", value)
	}
	for _, seg := range strings.Split(value, "/") {
		if seg == "" || seg == "." || seg == ".." {
			return fmt.Errorf("value %q does not match location.path", value)
		}
	}
	return nil
}

func resolveRef(root map[string]any, ref string) (map[string]any, error) {
	if !strings.HasPrefix(ref, "#/") {
		return nil, fmt.Errorf("unsupported ref %s", ref)
	}
	cur := any(root)
	for _, part := range strings.Split(strings.TrimPrefix(ref, "#/"), "/") {
		obj, ok := cur.(map[string]any)
		if !ok {
			return nil, fmt.Errorf("ref %s broke at %s", ref, part)
		}
		next, ok := obj[part]
		if !ok {
			return nil, fmt.Errorf("ref %s missing %s", ref, part)
		}
		cur = next
	}
	obj, ok := cur.(map[string]any)
	if !ok {
		return nil, fmt.Errorf("ref %s is not an object", ref)
	}
	return obj, nil
}

func num(v any) (int, bool) {
	switch n := v.(type) {
	case float64:
		return int(n), true
	case int:
		return n, true
	default:
		return 0, false
	}
}
