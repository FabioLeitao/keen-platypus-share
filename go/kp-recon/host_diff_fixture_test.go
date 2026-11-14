package main

import (
	"encoding/json"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"testing"
)

type hostObs struct {
	Proto   string `json:"proto"`
	Port    int    `json:"port"`
	State   string `json:"state"`
	Product string `json:"product"`
	Version string `json:"version"`
}

type hostScan struct {
	Host         string    `json:"host"`
	Observations []hostObs `json:"observations"`
}

type hostChange struct {
	Proto         string `json:"proto"`
	Port          int    `json:"port"`
	Product       string `json:"product"`
	VersionBefore string `json:"version_before"`
	VersionAfter  string `json:"version_after"`
}

type hostDiff struct {
	Host    string       `json:"host"`
	Added   []hostObs    `json:"added"`
	Removed []hostObs    `json:"removed"`
	Changed []hostChange `json:"changed"`
}

func diffHostScans(before, after hostScan) (hostDiff, error) {
	if before.Host == "" || before.Host != after.Host {
		return hostDiff{}, errHostMismatch
	}
	key := func(o hostObs) string {
		return o.Proto + "/" + strconv.Itoa(o.Port)
	}
	prev := map[string]hostObs{}
	for _, o := range before.Observations {
		prev[key(o)] = o
	}
	seen := map[string]struct{}{}
	out := hostDiff{Host: before.Host}
	for _, o := range after.Observations {
		k := key(o)
		seen[k] = struct{}{}
		old, ok := prev[k]
		if !ok {
			out.Added = append(out.Added, o)
			continue
		}
		if old.Product != o.Product || old.Version != o.Version || old.State != o.State {
			out.Changed = append(out.Changed, hostChange{
				Proto:         o.Proto,
				Port:          o.Port,
				Product:       o.Product,
				VersionBefore: old.Version,
				VersionAfter:  o.Version,
			})
		}
	}
	for _, o := range before.Observations {
		if _, ok := seen[key(o)]; !ok {
			out.Removed = append(out.Removed, o)
		}
	}
	sort.Slice(out.Added, func(i, j int) bool { return out.Added[i].Port < out.Added[j].Port })
	sort.Slice(out.Removed, func(i, j int) bool { return out.Removed[i].Port < out.Removed[j].Port })
	sort.Slice(out.Changed, func(i, j int) bool { return out.Changed[i].Port < out.Changed[j].Port })
	return out, nil
}

var errHostMismatch = hostDiffError("host scans must name the same non-empty host")

type hostDiffError string

func (e hostDiffError) Error() string { return string(e) }

func TestHostDiffFixture(t *testing.T) {
	dir := filepath.Join("testdata", "host-diff")
	var before, after hostScan
	var want hostDiff
	readJSON(t, filepath.Join(dir, "scan-a.json"), &before)
	readJSON(t, filepath.Join(dir, "scan-b.json"), &after)
	readJSON(t, filepath.Join(dir, "expected-diff.json"), &want)
	got, err := diffHostScans(before, after)
	if err != nil {
		t.Fatal(err)
	}
	if got.Host != want.Host || len(got.Added) != 1 || len(got.Removed) != 1 || len(got.Changed) != 1 {
		t.Fatalf("diff shape: %+v", got)
	}
	if got.Added[0] != want.Added[0] || got.Removed[0] != want.Removed[0] || got.Changed[0] != want.Changed[0] {
		t.Fatalf("got %+v want %+v", got, want)
	}
}

func readJSON(t *testing.T, path string, dest any) {
	t.Helper()
	b, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	if err := json.Unmarshal(b, dest); err != nil {
		t.Fatal(err)
	}
}
