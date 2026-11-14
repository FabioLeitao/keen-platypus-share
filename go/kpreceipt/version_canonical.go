package kpreceipt

import (
	"fmt"
	"regexp"
	"strconv"
	"strings"
)

// schemaVersionPattern is shared with kp-run-receipt.v1.schema.json (parity-tested).
const schemaVersionPattern = `^(0|[1-9][0-9]*)(\.(0|[1-9][0-9]*))?$`

var schemaVersionRE = regexp.MustCompile(schemaVersionPattern)

func validateCanonicalSchemaVersion(raw string) error {
	if raw == "" {
		return fmt.Errorf("empty schema_version")
	}
	if !schemaVersionRE.MatchString(raw) {
		return fmt.Errorf("schema_version must match MAJOR or MAJOR.MINOR without sign, spaces, or leading zeros")
	}
	return nil
}

// ParseSchemaVersion parses schema_version as MAJOR or MAJOR.MINOR ("1" means 1.0).
func ParseSchemaVersion(raw string) (major, minor int, err error) {
	if err := validateCanonicalSchemaVersion(raw); err != nil {
		return 0, 0, err
	}
	parts := strings.Split(raw, ".")
	if len(parts) > 2 {
		return 0, 0, fmt.Errorf("schema_version must be MAJOR or MAJOR.MINOR")
	}
	major, err = strconv.Atoi(parts[0])
	if err != nil {
		return 0, 0, fmt.Errorf("invalid schema_version major")
	}
	minor = 0
	if len(parts) == 2 {
		minor, err = strconv.Atoi(parts[1])
		if err != nil {
			return 0, 0, fmt.Errorf("invalid schema_version minor")
		}
	}
	return major, minor, nil
}
