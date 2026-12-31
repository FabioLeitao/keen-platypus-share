package kpinventory

import (
	"bytes"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// Operator-only corpus (never runs in check-all). Clone seven public repositories of distinct
// stacks into subdirectories of KP_INVENTORY_CORPUS_DIR, then:
//
//   export KP_INVENTORY_CORPUS_DIR=/path/to/corpus-parent
//   export KP_INVENTORY_PUBLIC_CORPUS=1
//   go test -count=1 ./... -run TestInventoryPublicCorpus
//
// Suggested layout (directory names must match; upstream URLs are operator choice):
//
//   go/     — e.g. a small Go OSS module with go.mod + go.sum
//   python/ — e.g. Python project with pyproject.toml or requirements.txt
//   node/   — e.g. Node/TypeScript repo with package.json (+ lockfile)
//   java/   — e.g. Maven or Gradle project
//   rust/   — e.g. Cargo.toml workspace or crate
//   iac/    — e.g. Dockerfile, Terraform, or Kubernetes manifests
//   clj/    — e.g. penpot/penpot (deps.edn, shadow-cljs.edn; #442)
//
// No network I/O in this test: missing clones skip with a message.

var publicCorpusStacks = []struct {
	dir          string
	wantSignalID string
}{
	{"go", "lang.go"},
	{"python", "lang.python"},
	{"node", "lang.javascript"},
	{"java", "lang.java"},
	{"rust", "lang.rust"},
	{"iac", "iac.dockerfile"},
	{"clj", "lang.clojure"},
}

func TestInventoryPublicCorpus(t *testing.T) {
	if os.Getenv("KP_INVENTORY_PUBLIC_CORPUS") != "1" {
		t.Skip("skipped: set KP_INVENTORY_PUBLIC_CORPUS=1 for operator public corpus (never in check-all)")
	}
	base := os.Getenv("KP_INVENTORY_CORPUS_DIR")
	if strings.TrimSpace(base) == "" {
		t.Skip("skipped: set KP_INVENTORY_CORPUS_DIR to the parent directory of cloned public repos")
	}
	for _, stack := range publicCorpusStacks {
		t.Run(stack.dir, func(t *testing.T) {
			root := filepath.Join(base, stack.dir)
			if _, err := os.Stat(root); err != nil {
				t.Skipf("skipped: clone missing at %s (%v)", root, err)
			}
			doc, err := Inventory(root)
			if err != nil {
				t.Fatalf("Inventory: %v", err)
			}
			if !signalPresent(doc.Signals, stack.wantSignalID) {
				t.Fatalf("expected signal %q in corpus repo %s", stack.wantSignalID, stack.dir)
			}
			b1, err := MarshalCanonical(doc)
			if err != nil {
				t.Fatal(err)
			}
			doc2, err := Inventory(root)
			if err != nil {
				t.Fatal(err)
			}
			b2, err := MarshalCanonical(doc2)
			if err != nil {
				t.Fatal(err)
			}
			if !bytes.Equal(b1, b2) {
				t.Fatal("non-deterministic inventory bytes on public corpus checkout")
			}
		})
	}
}

func signalPresent(signals []Signal, id string) bool {
	for _, s := range signals {
		if s.ID == id {
			return true
		}
	}
	return false
}
