package kpbaseline

import (
	"bytes"
	"encoding/json"
	"fmt"
	"io"

	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

// ParseFindingsJSON decodes a findings file: either a JSON array or {"findings":[...]}.
func ParseFindingsJSON(r io.Reader) ([]kpreceipt.Finding, error) {
	data, err := io.ReadAll(r)
	if err != nil {
		return nil, err
	}
	data = bytes.TrimSpace(data)
	if len(data) == 0 {
		return nil, fmt.Errorf("empty findings input")
	}
	if err := kpreceipt.CheckStrictJSON(data); err != nil {
		return nil, fmt.Errorf("decode findings document: %w", err)
	}
	if data[0] == '[' {
		if err := kpreceipt.CheckExactJSONArray(data, kpreceipt.Finding{}); err != nil {
			return nil, fmt.Errorf("decode findings array: %w", err)
		}
	} else {
		if err := kpreceipt.CheckExactJSONKeys(data, struct {
			Findings []kpreceipt.Finding `json:"findings"`
		}{}); err != nil {
			return nil, fmt.Errorf("decode findings document: %w", err)
		}
	}
	dec := json.NewDecoder(bytes.NewReader(data))
	dec.DisallowUnknownFields()
	if data[0] == '[' {
		var arr []kpreceipt.Finding
		if err := dec.Decode(&arr); err != nil {
			return nil, fmt.Errorf("decode findings array: %w", err)
		}
		return arr, nil
	}
	var doc struct {
		Findings []kpreceipt.Finding `json:"findings"`
	}
	if err := dec.Decode(&doc); err != nil {
		return nil, fmt.Errorf("decode findings document: %w", err)
	}
	return doc.Findings, nil
}
