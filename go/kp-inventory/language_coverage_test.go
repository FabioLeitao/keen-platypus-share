package kpinventory

import (
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"testing"
)

// inventoryOfFiles writes a synthetic tree (path -> body) and inventories it.
func inventoryOfFiles(t *testing.T, files map[string]string) Document {
	t.Helper()
	root := t.TempDir()
	for rel, body := range files {
		p := filepath.Join(root, filepath.FromSlash(rel))
		if err := os.MkdirAll(filepath.Dir(p), 0o755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(p, []byte(body), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	doc, err := Inventory(root)
	if err != nil {
		t.Fatal(err)
	}
	return doc
}

func signalPaths(doc Document, id string) []string {
	var out []string
	for _, s := range doc.Signals {
		if s.ID == id {
			out = append(out, s.Paths...)
		}
	}
	return out
}

func TestDetect_clojureManifests(t *testing.T) {
	cases := []struct {
		file, manifest, build string
	}{
		{"deps.edn", "manifest.deps.edn", "build.clojure_cli"},
		{"project.clj", "manifest.project.clj", "build.leiningen"},
		{"bb.edn", "manifest.bb.edn", ""},
		{"shadow-cljs.edn", "manifest.shadow.cljs.edn", ""},
	}
	for _, tc := range cases {
		t.Run(tc.file, func(t *testing.T) {
			rel := "app/" + tc.file
			doc := inventoryOfFiles(t, map[string]string{rel: "{}\n"})
			for _, id := range []string{"lang.clojure", tc.manifest, tc.build} {
				if id == "" {
					continue
				}
				if got := signalPaths(doc, id); !reflect.DeepEqual(got, []string{rel}) {
					t.Fatalf("%s paths %v, want [%s]", id, got, rel)
				}
			}
			if tc.build == "" && len(doc.Tree.BuildSystems) != 0 {
				t.Fatalf("%s names no build tool, got %v", tc.file, doc.Tree.BuildSystems)
			}
			if e := findPlan(PlanTools(doc, MissionCodeSecurity), "antq"); e == nil || !containsString(e.SignalIDs, "lang.clojure") {
				t.Fatalf("antq must be planned from lang.clojure, got %+v", e)
			}
		})
	}
}

func TestDetect_gradleLanguageFollowsSources(t *testing.T) {
	cases := []struct {
		name         string
		files        map[string]string
		java, kotlin []string
	}{
		{"kotlin only", map[string]string{
			"app/build.gradle.kts":              "plugins {}\n",
			"app/src/main/kotlin/demo/Main.kt":  "fun main() {}\n",
			"app/gradle/wrapper/wrapper.config": "x\n",
		}, nil, []string{"app/build.gradle.kts"}},
		{"java only", map[string]string{
			"build.gradle":         "plugins {}\n",
			"src/main/java/A.java": "class A {}\n",
		}, []string{"build.gradle"}, nil},
		{"mixed", map[string]string{
			"build.gradle":         "plugins {}\n",
			"src/main/java/A.java": "class A {}\n",
			"src/main/kotlin/B.KT": "class B\n",
		}, []string{"build.gradle"}, []string{"build.gradle"}},
		{"build scripts are not source", map[string]string{
			"build.gradle.kts":                "plugins {}\n",
			"settings.gradle.kts":             "\n",
			"buildSrc/conventions.gradle.kts": "\n",
		}, nil, nil},
		{"kts script is source", map[string]string{
			"build.gradle.kts":   "plugins {}\n",
			"tools/gen.main.kts": "println(1)\n",
		}, nil, []string{"build.gradle.kts"}},
		{"sibling java does not leak", map[string]string{
			"android/build.gradle": "plugins {}\n",
			"android/src/Main.kt":  "class Main\n",
			"android-old/A.java":   "class A {}\n",
		}, nil, []string{"android/build.gradle"}},
		{"maven keeps java", map[string]string{
			"pom.xml": "<project/>\n",
		}, []string{"pom.xml"}, nil},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			doc := inventoryOfFiles(t, tc.files)
			if got := signalPaths(doc, "lang.java"); !reflect.DeepEqual(got, tc.java) {
				t.Fatalf("lang.java %v want %v", got, tc.java)
			}
			if got := signalPaths(doc, "lang.kotlin"); !reflect.DeepEqual(got, tc.kotlin) {
				t.Fatalf("lang.kotlin %v want %v", got, tc.kotlin)
			}
			for rel := range tc.files {
				if filepath.Base(rel) == "build.gradle" || filepath.Base(rel) == "build.gradle.kts" {
					if !containsString(signalPaths(doc, "build.gradle"), rel) {
						t.Fatalf("build.gradle signal lost %s", rel)
					}
				}
			}
		})
	}
}

func TestUndetectedLanguages_declaredNeverSignalled(t *testing.T) {
	doc := inventoryOfFiles(t, map[string]string{
		"go.mod":            "module example.test/x\n",
		"main.go":           "package main\n",
		"ios/B.swift":       "import UIKit\n",
		"ios/A.swift":       "import UIKit\n",
		"ui/main.dart":      "void main() {}\n",
		"native/x.c":        "int x;\n",
		"native/y.CPP":      "int y;\n",
		"scripts/tool.py":   "print(1)\n",
		"node_modules/z.rb": "puts 1\n",
	})
	want := []Evidence{
		{Path: "ios/A.swift", Kind: "undetected_language.swift"},
		{Path: "native/x.c", Kind: "undetected_language.c"},
		{Path: "native/y.CPP", Kind: "undetected_language.cpp"},
		{Path: "node_modules", Kind: "node_modules"},
		{Path: "scripts/tool.py", Kind: "undetected_language.python"},
		{Path: "ui/main.dart", Kind: "undetected_language.dart"},
	}
	if !reflect.DeepEqual(doc.Tree.Boundaries, want) {
		t.Fatalf("boundaries\n got %v\nwant %v", doc.Tree.Boundaries, want)
	}
	for _, s := range doc.Signals {
		if strings.Contains(s.ID, "undetected") || strings.HasPrefix(s.ID, "lang.") && s.ID != "lang.go" {
			t.Fatalf("invented signal %+v", s)
		}
	}
	if got := UndetectedLanguages(doc); !reflect.DeepEqual(got, []string{"c", "cpp", "dart", "python", "swift"}) {
		t.Fatalf("UndetectedLanguages %v", got)
	}
}

func TestUndetectedLanguages_emptyWhenDetected(t *testing.T) {
	doc := inventoryOfFiles(t, map[string]string{
		"deps.edn":     "{}\n",
		"src/core.clj": "(ns core)\n",
		"README.md":    "x\n",
	})
	if got := UndetectedLanguages(doc); len(got) != 0 {
		t.Fatalf("detected language reported as gap: %v", got)
	}
}
