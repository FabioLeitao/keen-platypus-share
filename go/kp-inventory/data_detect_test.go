package kpinventory

import "testing"

func TestDataCandidatePath_rules(t *testing.T) {
	cases := []struct {
		path string
		want bool
	}{
		{"testdata/foo.csv", true},
		{"fixtures/seed.json", true},
		{"seeds/dump.sql", true},
		{"fixture/log/app.log", true},
		{"migrations/001.sql", true},
		{"reports/out.csv", true},
		{"package.json", false},
		{"src/main.go", false},
		{"testdata/readme.txt", true},
		{"docs/notes.txt", false},
	}
	for _, tc := range cases {
		if got := isDataCandidatePath(tc.path); got != tc.want {
			t.Fatalf("%q: got %v want %v (kind %q)", tc.path, got, tc.want, dataCandidateKind(tc.path))
		}
	}
}
