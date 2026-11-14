package kpbaseline

import (
	"errors"
	"fmt"
	"strconv"
	"strings"
)

// BaselineSchemaMajor is the only supported baseline/suppressions major version today.
const BaselineSchemaMajor = 1

// BaselineSupportedMinor is the highest minor version this validator accepts (inclusive).
const BaselineSupportedMinor = 0

// ErrNewerMinor means the document minor version is newer than this validator supports.
var ErrNewerMinor = errors.New("newer_minor")

// ErrUnsupportedMajor means the document major version is not supported.
var ErrUnsupportedMajor = errors.New("unsupported_major")

// ParseSchemaVersion parses schema_version as MAJOR or MAJOR.MINOR ("1" means 1.0).
func ParseSchemaVersion(raw string) (major, minor int, err error) {
	raw = strings.TrimSpace(raw)
	if raw == "" {
		return 0, 0, fmt.Errorf("empty schema_version")
	}
	parts := strings.Split(raw, ".")
	if len(parts) > 2 {
		return 0, 0, fmt.Errorf("schema_version must be MAJOR or MAJOR.MINOR")
	}
	major, err = strconv.Atoi(parts[0])
	if err != nil || major < 0 {
		return 0, 0, fmt.Errorf("invalid schema_version major")
	}
	minor = 0
	if len(parts) == 2 {
		minor, err = strconv.Atoi(parts[1])
		if err != nil || minor < 0 {
			return 0, 0, fmt.Errorf("invalid schema_version minor")
		}
	}
	return major, minor, nil
}

func checkBaselineSchemaVersion(raw string) error {
	major, minor, err := ParseSchemaVersion(raw)
	if err != nil {
		return err
	}
	if major != BaselineSchemaMajor {
		return ErrUnsupportedMajor
	}
	if minor > BaselineSupportedMinor {
		return ErrNewerMinor
	}
	return nil
}
