package kpreceipt

import (
	"bytes"
	"encoding/json"
	"fmt"
	"reflect"
	"strings"
)

// CheckExactJSONKeys rejects JSON object keys that do not match struct json tags exactly
// (encoding/json matches keys case-insensitively; security receipts must not).
func CheckExactJSONKeys(data []byte, sample interface{}) error {
	typ := reflect.TypeOf(sample)
	for typ.Kind() == reflect.Ptr {
		typ = typ.Elem()
	}
	if typ.Kind() != reflect.Struct {
		return fmt.Errorf("strict JSON: sample must be a struct")
	}
	dec := json.NewDecoder(bytes.NewReader(data))
	tok, err := dec.Token()
	if err != nil {
		return fmt.Errorf("strict JSON: %w", err)
	}
	d, ok := tok.(json.Delim)
	if !ok || d != '{' {
		return fmt.Errorf("strict JSON: root value must be a JSON object")
	}
	return exactKeysObject(dec, typ, "$")
}

// CheckExactJSONArray applies exact key rules to each object in a top-level JSON array.
func CheckExactJSONArray(data []byte, elemSample interface{}) error {
	elemType := reflect.TypeOf(elemSample)
	for elemType.Kind() == reflect.Ptr {
		elemType = elemType.Elem()
	}
	dec := json.NewDecoder(bytes.NewReader(data))
	tok, err := dec.Token()
	if err != nil {
		return fmt.Errorf("strict JSON: %w", err)
	}
	d, ok := tok.(json.Delim)
	if !ok || d != '[' {
		return fmt.Errorf("strict JSON: root value must be a JSON array")
	}
	idx := 0
	for dec.More() {
		if err := exactKeysValue(dec, elemType, fmt.Sprintf("$[%d]", idx)); err != nil {
			return err
		}
		idx++
	}
	tok, err = dec.Token()
	if err != nil {
		return fmt.Errorf("strict JSON: %w", err)
	}
	if d, ok := tok.(json.Delim); !ok || d != ']' {
		return fmt.Errorf("strict JSON: expected ]")
	}
	return nil
}

func exactKeysObject(dec *json.Decoder, structType reflect.Type, path string) error {
	seen := make(map[string]bool)
	for {
		tok, err := dec.Token()
		if err != nil {
			return fmt.Errorf("strict JSON: %w", err)
		}
		if d, ok := tok.(json.Delim); ok && d == '}' {
			return nil
		}
		key, ok := tok.(string)
		if !ok {
			return fmt.Errorf("strict JSON: expected object key at %s", path)
		}
		for existing := range seen {
			if strings.EqualFold(existing, key) && existing != key {
				return fmt.Errorf("strict JSON: case-variant duplicate keys %q and %q at %s", existing, key, path)
			}
		}
		if seen[key] {
			return fmt.Errorf("strict JSON: duplicate key %q at %s", key, path)
		}
		seen[key] = true
		ft, err := exactKeyFieldType(structType, key, path)
		if err != nil {
			return err
		}
		childPath := strictJoinPath(path, key)
		if err := exactKeysValue(dec, ft, childPath); err != nil {
			return err
		}
	}
}

func exactKeysArray(dec *json.Decoder, elemType reflect.Type, path string) error {
	idx := 0
	for dec.More() {
		if err := exactKeysValue(dec, elemType, fmt.Sprintf("%s[%d]", path, idx)); err != nil {
			return err
		}
		idx++
	}
	tok, err := dec.Token()
	if err != nil {
		return fmt.Errorf("strict JSON: %w", err)
	}
	if d, ok := tok.(json.Delim); !ok || d != ']' {
		return fmt.Errorf("strict JSON: expected ] at %s", path)
	}
	return nil
}

func exactKeysValue(dec *json.Decoder, typ reflect.Type, path string) error {
	if typ == nil {
		tok, err := dec.Token()
		if err != nil {
			return fmt.Errorf("strict JSON: %w", err)
		}
		return exactKeysSkipValue(dec, tok)
	}
	fieldKind := typ.Kind()
	for typ.Kind() == reflect.Ptr {
		typ = typ.Elem()
	}
	tok, err := dec.Token()
	if err != nil {
		return fmt.Errorf("strict JSON: %w", err)
	}
	if tok == nil {
		switch fieldKind {
		case reflect.Ptr, reflect.Slice, reflect.Map, reflect.Struct:
			return fmt.Errorf("strict JSON: null value at %s is not allowed", path)
		default:
			return nil
		}
	}
	switch v := tok.(type) {
	case json.Delim:
		switch v {
		case '{':
			if typ.Kind() != reflect.Struct {
				return fmt.Errorf("strict JSON: unexpected object at %s", path)
			}
			return exactKeysObject(dec, typ, path)
		case '[':
			if typ.Kind() != reflect.Slice {
				return fmt.Errorf("strict JSON: unexpected array at %s", path)
			}
			return exactKeysArray(dec, typ.Elem(), path)
		default:
			return fmt.Errorf("strict JSON: invalid delimiter %q at %s", v, path)
		}
	default:
		return nil
	}
}

func exactKeysSkipValue(dec *json.Decoder, tok json.Token) error {
	switch v := tok.(type) {
	case json.Delim:
		switch v {
		case '{':
			for {
				t, err := dec.Token()
				if err != nil {
					return err
				}
				if d, ok := t.(json.Delim); ok && d == '}' {
					return nil
				}
				if err := exactKeysSkipValue(dec, t); err != nil {
					return err
				}
			}
		case '[':
			for dec.More() {
				t, err := dec.Token()
				if err != nil {
					return err
				}
				if err := exactKeysSkipValue(dec, t); err != nil {
					return err
				}
			}
			t, err := dec.Token()
			if err != nil {
				return err
			}
			if d, ok := t.(json.Delim); !ok || d != ']' {
				return fmt.Errorf("strict JSON: expected ]")
			}
			return nil
		default:
			return fmt.Errorf("strict JSON: invalid delimiter %q", v)
		}
	default:
		return nil
	}
}

func exactKeyFieldType(structType reflect.Type, key, path string) (reflect.Type, error) {
	if structType.Kind() != reflect.Struct {
		return nil, fmt.Errorf("strict JSON: unexpected key %q at %s", key, path)
	}
	exact := jsonTagsForStruct(structType)
	if ft, ok := exact[key]; ok {
		return ft, nil
	}
	for tag := range exact {
		if strings.EqualFold(tag, key) && tag != key {
			return nil, fmt.Errorf("strict JSON: key %q at %s must be spelled exactly %q", key, path, tag)
		}
	}
	return nil, fmt.Errorf("strict JSON: unknown field %q at %s", key, path)
}

func jsonTagsForStruct(t reflect.Type) map[string]reflect.Type {
	exact := make(map[string]reflect.Type)
	for i := 0; i < t.NumField(); i++ {
		sf := t.Field(i)
		name := parseJSONTagName(sf.Tag.Get("json"))
		if name == "" || name == "-" {
			continue
		}
		exact[name] = sf.Type
	}
	return exact
}

func parseJSONTagName(tag string) string {
	if tag == "" {
		return ""
	}
	if idx := strings.Index(tag, ","); idx >= 0 {
		tag = tag[:idx]
	}
	return tag
}
