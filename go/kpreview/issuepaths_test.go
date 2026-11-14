package kpreview

import (
	"os"
	"path/filepath"
	"testing"
)

func TestExtractPathsSharedPrefixList(t *testing.T) {
	body := "All three synthetic-DB handlers (`handlers/Handle-target_mongodb.ps1`, `Handle-target_postgres.ps1`, `Handle-target_mariadb.ps1`) publish credentials."
	got := ExtractPathsFromIssueBody(body)
	want := []string{
		"handlers/Handle-target_mongodb.ps1",
		"handlers/Handle-target_postgres.ps1",
		"handlers/Handle-target_mariadb.ps1",
	}
	if len(got) != len(want) {
		t.Fatalf("got %#v", got)
	}
	for i := range want {
		if got[i] != want[i] {
			t.Fatalf("got %#v want %#v", got, want)
		}
	}
}

func TestExtractPathsSharedPrefixInsideOneBacktick(t *testing.T) {
	body := "see `handlers/Handle-target_mongodb.ps1, Handle-target_postgres.ps1`"
	got := ExtractPathsFromIssueBody(body)
	if len(got) != 2 || got[1] != "handlers/Handle-target_postgres.ps1" {
		t.Fatalf("got %#v", got)
	}
}

func TestExtractPathsPrefixDoesNotCrossProse(t *testing.T) {
	body := "touch `handlers/Handle-target_mongodb.ps1` before reading `README.md`"
	got := ExtractPathsFromIssueBody(body)
	if len(got) != 2 || got[1] != "README.md" {
		t.Fatalf("got %#v", got)
	}
}

func TestExtractPathsTraversalIsEmitted(t *testing.T) {
	got := ExtractPathsFromIssueBody("please read `../../../etc/passwd`")
	if len(got) != 1 || got[0] != "../../../etc/passwd" {
		t.Fatalf("got %#v", got)
	}
	if ExtractPathsFromIssueBody("bind `0.0.0.0`") != nil {
		t.Fatal("bare IP must stay out")
	}
}

func TestExtractPathsPrefixResetsOnNonFileBacktick(t *testing.T) {
	body := "All three (`handlers/Handle-target_mongodb.ps1`, `Handle-target_postgres.ps1`, `Handle-target_mariadb.ps1`) publish via `-p \"${CHOSEN_PORT}:<db-port>\"` on `0.0.0.0`."
	got := ExtractPathsFromIssueBody(body)
	want := []string{
		"handlers/Handle-target_mongodb.ps1",
		"handlers/Handle-target_postgres.ps1",
		"handlers/Handle-target_mariadb.ps1",
	}
	if len(got) != len(want) {
		t.Fatalf("got %#v", got)
	}
	for i := range want {
		if got[i] != want[i] {
			t.Fatalf("got %#v want %#v", got, want)
		}
	}
}

func TestExtractPathsSharedPrefixExistsUnderRoot(t *testing.T) {
	body := "Touches `fpc/common/kpcommon.pas`, `README.md` and more."
	root := t.TempDir()
	writeRepoFile(t, root, "fpc/common/kpcommon.pas")
	writeRepoFile(t, root, "README.md")
	got := ExtractPathsFromIssueBodyUnder(body, root)
	want := []string{"fpc/common/kpcommon.pas", "README.md"}
	assertPaths(t, got, want)

	root = t.TempDir()
	writeRepoFile(t, root, "handlers/Handle-target_postgres.ps1")
	writeRepoFile(t, root, "handlers/Handle-target_mysql.ps1")
	writeRepoFile(t, root, "handlers/Handle-target_mongo.ps1")
	body = "(`handlers/Handle-target_postgres.ps1`, `Handle-target_mysql.ps1`, `Handle-target_mongo.ps1`)"
	got = ExtractPathsFromIssueBodyUnder(body, root)
	want = []string{
		"handlers/Handle-target_postgres.ps1",
		"handlers/Handle-target_mysql.ps1",
		"handlers/Handle-target_mongo.ps1",
	}
	assertPaths(t, got, want)

	root = t.TempDir()
	body = "Touches `fpc/common/kpcommon.pas`, `README.md` and more."
	got = ExtractPathsFromIssueBodyUnder(body, root)
	want = []string{"fpc/common/kpcommon.pas", "fpc/common/README.md"}
	assertPaths(t, got, want)

	root = t.TempDir()
	writeRepoFile(t, root, "fpc/common/README.md")
	writeRepoFile(t, root, "README.md")
	got = ExtractPathsFromIssueBodyUnder(body, root)
	want = []string{"fpc/common/kpcommon.pas", "fpc/common/README.md"}
	assertPaths(t, got, want)
}

func TestExtractPathsSharedPrefixTraversalStaysInsideRoot(t *testing.T) {
	root := t.TempDir()
	name := "kp220-escape.md"
	outside := filepath.Join(root, "..", name)
	if err := os.WriteFile(outside, []byte("x\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = os.Remove(outside) })
	writeRepoFile(t, root, name)
	body := "see `foo/../../" + name + "`, `" + name + "`"
	got := ExtractPathsFromIssueBodyUnder(body, root)
	want := []string{"foo/../../" + name, name}
	assertPaths(t, got, want)
}

func writeRepoFile(t *testing.T, root, rel string) {
	t.Helper()
	abs := filepath.Join(root, filepath.FromSlash(rel))
	if err := os.MkdirAll(filepath.Dir(abs), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(abs, []byte("x\n"), 0o644); err != nil {
		t.Fatal(err)
	}
}

func assertPaths(t *testing.T, got, want []string) {
	t.Helper()
	if len(got) != len(want) {
		t.Fatalf("got %#v want %#v", got, want)
	}
	for i := range want {
		if got[i] != want[i] {
			t.Fatalf("got %#v want %#v", got, want)
		}
	}
}
