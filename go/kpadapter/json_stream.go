package kpadapter

import (
	"bytes"
	"encoding/json"
	"errors"
	"io"
)

// parseJSONStream decodes concatenated JSON values (govulncheck -format=json).
func parseJSONStream(raw []byte, fn func(map[string]json.RawMessage) error) error {
	raw = trimJSONStdout(raw)
	dec := json.NewDecoder(bytes.NewReader(raw))
	for {
		var obj map[string]json.RawMessage
		if err := dec.Decode(&obj); err != nil {
			if errors.Is(err, io.EOF) {
				return nil
			}
			return err
		}
		if len(obj) == 0 {
			continue
		}
		if err := fn(obj); err != nil {
			return err
		}
	}
}
