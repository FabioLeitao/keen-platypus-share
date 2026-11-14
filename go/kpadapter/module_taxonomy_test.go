package kpadapter

import (
	"testing"

	"github.com/DataBoar/keen-platypus/go/kpmodule"
)

func TestBuiltinAdapters_haveModuleTaxonomy(t *testing.T) {
	for _, id := range BuiltinAdapterIDs() {
		mod, err := kpmodule.ModuleForAdapter(id)
		if err != nil {
			t.Fatalf("adapter %q: %v", id, err)
		}
		if string(mod) == "" {
			t.Fatalf("adapter %q: empty module", id)
		}
	}
}
