package kpinventory

// InventoryDigestForReceipt returns the receipt inventory_digest value: canonical
// tree+signals digest (host_tools excluded). Matches Document.DigestTreeSignals.
func InventoryDigestForReceipt(doc Document) string {
	return doc.DigestTreeSignals
}

// InventoryTruncatedForReceipt reports whether the walk hit provisional caps
// (tree.scan.truncated). Receipt writers must set inventory_truncated accordingly.
func InventoryTruncatedForReceipt(doc Document) bool {
	return doc.Tree.Scan.Truncated
}

// InventoryTruncationForReceipt copies the walk reasons and the caps that produced them.
// Nil when the walk was not truncated.
func InventoryTruncationForReceipt(doc Document) (reasons []string, maxFileBytes, maxFiles int, ok bool) {
	if !doc.Tree.Scan.Truncated {
		return nil, 0, 0, false
	}
	reasons = append([]string(nil), doc.Tree.Scan.TruncationReasons...)
	return reasons, doc.Limits.MaxFileBytes, doc.Limits.MaxFiles, true
}
