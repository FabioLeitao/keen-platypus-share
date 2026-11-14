package kpinventory

import (
	"bytes"
	"encoding/json"
)

// MarshalCanonical emits UTF-8 JSON with a trailing newline and no indentation.
func MarshalCanonical(doc Document) ([]byte, error) {
	var buf bytes.Buffer
	enc := json.NewEncoder(&buf)
	enc.SetEscapeHTML(false)
	if err := enc.Encode(doc); err != nil {
		return nil, err
	}
	return buf.Bytes(), nil
}
