package kppolicy

import (
	"errors"
	"fmt"
	"strconv"
	"strings"
)

// PolicySchemaMajor is the only supported policy major version today.
const PolicySchemaMajor = 1

// PolicySupportedMinor is the highest minor version this validator accepts (inclusive).
const PolicySupportedMinor = 0

// ErrNewerMinor means the document minor version is newer than this validator supports.
var ErrNewerMinor = errors.New("newer_minor")

// ErrUnsupportedMajor means the document major version is not supported.
var ErrUnsupportedMajor = errors.New("unsupported_major")

func checkPolicySchemaVersion(raw string) error {
	raw = strings.TrimSpace(raw)
	if raw == "" {
		return fmt.Errorf("empty schema_version")
	}
	parts := strings.Split(raw, ".")
	if len(parts) > 2 {
		return fmt.Errorf("schema_version must be MAJOR or MAJOR.MINOR")
	}
	major, err := strconv.Atoi(parts[0])
	if err != nil || major < 0 {
		return fmt.Errorf("invalid schema_version major")
	}
	minor := 0
	if len(parts) == 2 {
		minor, err = strconv.Atoi(parts[1])
		if err != nil || minor < 0 {
			return fmt.Errorf("invalid schema_version minor")
		}
	}
	if major != PolicySchemaMajor {
		return ErrUnsupportedMajor
	}
	if minor > PolicySupportedMinor {
		return ErrNewerMinor
	}
	return nil
}
