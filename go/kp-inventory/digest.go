package kpinventory

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"sort"
)

// DigestTreeSignals returns SHA-256 hex of canonical JSON over tree and signals only (host_tools excluded).
func DigestTreeSignals(tree TreeSection, signals []Signal) string {
	payload := struct {
		Tree    TreeSection `json:"tree"`
		Signals []Signal    `json:"signals"`
	}{
		Tree:    tree,
		Signals: signals,
	}
	return sha256Hex(mustCanonicalJSON(payload))
}

// DigestHostTools returns SHA-256 hex of canonical JSON over host_tools (sorted by name).
func DigestHostTools(tools []HostTool) string {
	sorted := append([]HostTool{}, tools...)
	sortHostTools(sorted)
	return sha256Hex(mustCanonicalJSON(sorted))
}

func digestTreeSignals(tree TreeSection, signals []Signal) string {
	return DigestTreeSignals(tree, signals)
}

func digestHostTools(tools []HostTool) string {
	return DigestHostTools(tools)
}

func sortHostTools(tools []HostTool) {
	sort.Slice(tools, func(i, j int) bool {
		return tools[i].Name < tools[j].Name
	})
}

func mustCanonicalJSON(v any) []byte {
	b, err := json.Marshal(v)
	if err != nil {
		panic(err)
	}
	return b
}

func sha256Hex(b []byte) string {
	sum := sha256.Sum256(b)
	return hex.EncodeToString(sum[:])
}
