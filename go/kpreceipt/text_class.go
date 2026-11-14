package kpreceipt

import (
	"fmt"
	"reflect"
	"strings"
)

type stringFieldClass int

const (
	classIdentifier stringFieldClass = 1
	classPath       stringFieldClass = 2
	classTimestamp  stringFieldClass = 3
	classHexDigest  stringFieldClass = 4
	classEnum       stringFieldClass = 5
	classToolPath   stringFieldClass = 6
)

// receiptStringFieldClasses maps every string field in receipt/finding types to a hygiene class.
// TestReceiptStringFields_allClassified fails if a new string field lacks an entry.
var receiptStringFieldClasses = map[string]stringFieldClass{
	"RunReceipt.SchemaVersion":      classIdentifier,
	"RunReceipt.RunID":              classHexDigest,
	"RunReceipt.Surface":            classIdentifier,
	"RunReceipt.Repo":               classIdentifier,
	"RunReceipt.Mission":            classIdentifier,
	"RunReceipt.BaseSHA":            classHexDigest,
	"RunReceipt.HeadSHA":            classHexDigest,
	"RunReceipt.Scope":              classIdentifier,
	"RunReceipt.InventoryDigest":    classHexDigest,
	"RunReceipt.InstructionsDigest": classHexDigest,
	"Timings.StartedAt":             classTimestamp,
	"Timings.FinishedAt":            classTimestamp,
	"ToolRecord.Name":               classIdentifier,
	"ToolRecord.Version":            classIdentifier,
	"ToolRecord.Path":               classToolPath,
	"ToolRecord.Digest":             classHexDigest,
	"ToolRecord.Coverage":           classEnum,
	"ToolRecord.CoverageReason":     classIdentifier,
	"ToolRecord.Module":             classIdentifier,
	"HarnessRecord.Name":            classIdentifier,
	"HarnessRecord.Version":         classIdentifier,
	"HarnessRecord.Mode":            classIdentifier,
	"HarnessRecord.Profile":         classIdentifier,
	"EgressRecord.State":            classEnum,
	"EgressRecord.Provider":         classIdentifier,
	"EgressRecord.Model":            classIdentifier,
	"EgressRecord.Tier":             classIdentifier,
	"ModelRecord.Requested":         classIdentifier,
	"ModelRecord.Effective":         classIdentifier,
	"ClaimsDropped.ReasonsDigest":   classHexDigest,
	"Location.Path":                 classPath,
	"Location.SnapshotSHA":          classHexDigest,
	"Finding.Commit":                classHexDigest,
	"Finding.RuleID":                classIdentifier,
	"Finding.Tool":                  classIdentifier,
	"Finding.Module":                classIdentifier,
	"Finding.ToolSeverity":          classIdentifier,
	"Finding.CandidateState":        classEnum,
	"Finding.CandidateReason":       classIdentifier,
	"Confirmation.Source":           classEnum,
	"Confirmation.Tool":             classIdentifier,
	"Confirmation.Evidence":         classIdentifier,
}

func applyStringClass(field string, val string, class stringFieldClass) error {
	switch class {
	case classIdentifier:
		return checkIdentifierText(field, val)
	case classPath:
		return checkPathText(field, val)
	case classToolPath:
		return checkToolPathHygiene(field, val)
	case classTimestamp:
		return checkTimestampText(field, val)
	case classHexDigest:
		if val == "" {
			return nil
		}
		return checkIdentifierText(field, val)
	case classEnum:
		return checkIdentifierText(field, val)
	default:
		return fmt.Errorf("unknown text class for %s", field)
	}
}

func validateReceiptTextHygiene(receipt *RunReceipt) error {
	if receipt == nil {
		return nil
	}
	if err := validateStructText("RunReceipt", receipt); err != nil {
		return err
	}
	for i, tool := range receipt.Tools {
		if err := validateStructText(fmt.Sprintf("tools[%d]", i), &tool); err != nil {
			return err
		}
		for j, sid := range tool.SignalIDs {
			if err := checkIdentifierText(fmt.Sprintf("tools[%d].signal_ids[%d]", i, j), sid); err != nil {
				return err
			}
		}
	}
	if receipt.Harness != nil {
		if err := validateStructText("harness", receipt.Harness); err != nil {
			return err
		}
	}
	if receipt.Model != nil {
		if err := validateStructText("model", receipt.Model); err != nil {
			return err
		}
	}
	if receipt.ClaimsDropped != nil {
		if err := validateStructText("claims_dropped", receipt.ClaimsDropped); err != nil {
			return err
		}
	}
	for i, f := range receipt.Findings {
		if err := validateStructText(fmt.Sprintf("finding[%d]", i), &f); err != nil {
			return err
		}
		if err := validateStructText(fmt.Sprintf("finding[%d].location", i), &f.Location); err != nil {
			return err
		}
		for j, c := range f.Confirmations {
			if err := validateStructText(fmt.Sprintf("finding[%d].confirmations[%d]", i, j), &c); err != nil {
				return err
			}
		}
	}
	egressField := "egress"
	if err := validateStructText(egressField, &receipt.Egress); err != nil {
		return err
	}
	if err := validateStructText("timings", &receipt.Timings); err != nil {
		return err
	}
	return nil
}

func validateStructText(prefix string, v any) error {
	t := reflect.TypeOf(v)
	if t.Kind() == reflect.Ptr {
		if reflect.ValueOf(v).IsNil() {
			return nil
		}
		t = t.Elem()
	}
	if t.Kind() != reflect.Struct {
		return nil
	}
	typeName := t.Name()
	val := reflect.ValueOf(v)
	if val.Kind() == reflect.Ptr {
		val = val.Elem()
	}
	for i := 0; i < t.NumField(); i++ {
		f := t.Field(i)
		if f.Type.Kind() != reflect.String {
			continue
		}
		key := typeName + "." + f.Name
		class, ok := receiptStringFieldClasses[key]
		if !ok {
			return fmt.Errorf("unclassified string field %s", key)
		}
		fieldPath := prefix + "." + jsonFieldName(f)
		s := val.Field(i).String()
		if err := applyStringClass(fieldPath, s, class); err != nil {
			return err
		}
	}
	return nil
}

func jsonFieldName(f reflect.StructField) string {
	tag := f.Tag.Get("json")
	if tag == "" {
		return strings.ToLower(f.Name)
	}
	name, _, _ := strings.Cut(tag, ",")
	if name == "-" {
		return f.Name
	}
	return name
}
