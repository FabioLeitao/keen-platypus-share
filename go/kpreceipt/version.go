package kpreceipt

import "errors"

// ReceiptSchemaMajor is the only supported receipt major version today.
const ReceiptSchemaMajor = 1

// ReceiptSupportedMinor is the highest minor version this validator accepts (inclusive).
// Bump when optional receipt fields ship; goldens at "1" / "1.0" stay valid.
const ReceiptSupportedMinor = 9

// ErrNewerMinor means the receipt minor version is newer than this validator supports.
var ErrNewerMinor = errors.New("newer_minor")

// ErrUnsupportedMajor means the receipt major version is not supported.
var ErrUnsupportedMajor = errors.New("unsupported_major")

func checkReceiptSchemaVersion(raw string) error {
	major, minor, err := ParseSchemaVersion(raw)
	if err != nil {
		return err
	}
	if major != ReceiptSchemaMajor {
		return ErrUnsupportedMajor
	}
	if minor > ReceiptSupportedMinor {
		return ErrNewerMinor
	}
	return nil
}
