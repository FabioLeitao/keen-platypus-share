package kpinventory

import (
	"bytes"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

var inventoryGoldenStacks = []string{
	"go",
	"python",
	"node-ts",
	"java",
	"rust",
	"iac-heavy",
}

func TestMain(m *testing.M) {
	for _, kv := range os.Environ() {
		if name, _, ok := strings.Cut(kv, "="); ok && strings.HasPrefix(name, "GIT_") {
			os.Unsetenv(name)
		}
	}
	SetHostProbe(HermeticHostProbe())
	code := m.Run()
	ResetHostProbe()
	os.Exit(code)
}

func TestInventoryGoldenStacks(t *testing.T) {
	for _, stack := range inventoryGoldenStacks {
		t.Run(stack, func(t *testing.T) {
			runInventoryGolden(t, stack)
		})
	}
}

func TestInventoryDeterministic(t *testing.T) {
	for _, stack := range inventoryGoldenStacks {
		t.Run(stack, func(t *testing.T) {
			root := filepath.Join("testdata", "repos", stack)
			doc1, err := Inventory(root)
			if err != nil {
				t.Fatalf("Inventory first: %v", err)
			}
			doc2, err := Inventory(root)
			if err != nil {
				t.Fatalf("Inventory second: %v", err)
			}
			b1, err := MarshalCanonical(doc1)
			if err != nil {
				t.Fatal(err)
			}
			b2, err := MarshalCanonical(doc2)
			if err != nil {
				t.Fatal(err)
			}
			if !bytes.Equal(b1, b2) {
				t.Fatalf("non-deterministic output for stack %s", stack)
			}
		})
	}
}

func runInventoryGolden(t *testing.T, stack string) {
	t.Helper()
	root := filepath.Join("testdata", "repos", stack)
	golden := filepath.Join("testdata", "golden", stack+".inventory.json")
	doc, err := Inventory(root)
	if err != nil {
		t.Fatalf("Inventory: %v", err)
	}
	got, err := MarshalCanonical(doc)
	if err != nil {
		t.Fatalf("MarshalCanonical: %v", err)
	}
	if os.Getenv("KP_INVENTORY_UPDATE_GOLDEN") == "1" {
		if err := os.MkdirAll(filepath.Dir(golden), 0o755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(golden, got, 0o644); err != nil {
			t.Fatal(err)
		}
		t.Logf("updated golden %s", golden)
		return
	}
	want, err := os.ReadFile(golden)
	if err != nil {
		t.Fatalf("read golden: %v (run KP_INVENTORY_UPDATE_GOLDEN=1 go test to create)", err)
	}
	if !bytes.Equal(got, want) {
		t.Fatalf("golden mismatch for %s\n--- got\n%s", stack, string(got))
	}
}
