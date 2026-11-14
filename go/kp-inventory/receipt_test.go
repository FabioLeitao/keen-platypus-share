package kpinventory

import (
	"path/filepath"
	"testing"
)

func TestReceiptFieldsMatchDocumentDigests(t *testing.T) {
	root := filepath.Join("testdata", "repos", "go")
	doc, err := Inventory(root)
	if err != nil {
		t.Fatal(err)
	}
	if InventoryDigestForReceipt(doc) != doc.DigestTreeSignals {
		t.Fatal("InventoryDigestForReceipt must equal DigestTreeSignals")
	}
	if InventoryTruncatedForReceipt(doc) != doc.Tree.Scan.Truncated {
		t.Fatal("InventoryTruncatedForReceipt must equal tree.scan.truncated")
	}
}
