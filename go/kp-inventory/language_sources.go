package kpinventory

import (
	"path"
	"sort"
	"strings"
)

// undetectedLanguagePrefix marks a tree.boundaries kind: source files of a language were seen by
// extension, but nothing in the tree made KP emit that language's signal (#442). It is declared
// coverage, not a signal: buildSignals skips it, so no adapter is ever planned from it.
const undetectedLanguagePrefix = "undetected_language."

// sourceExtensions maps a lowercase file extension to a language id. Ambiguous extensions
// (.m, .h, .pp, .fs) are left out: a guess would be an invented fact.
var sourceExtensions = map[string]string{
	".c":     "c",
	".cc":    "cpp",
	".cpp":   "cpp",
	".cxx":   "cpp",
	".hpp":   "cpp",
	".clj":   "clojure",
	".cljc":  "clojure",
	".cljs":  "clojure",
	".cs":    "csharp",
	".dart":  "dart",
	".erl":   "erlang",
	".ex":    "elixir",
	".exs":   "elixir",
	".go":    "go",
	".hs":    "haskell",
	".java":  "java",
	".jl":    "julia",
	".js":    "javascript",
	".jsx":   "javascript",
	".kt":    "kotlin",
	".kts":   "kotlin",
	".lua":   "lua",
	".mm":    "objective-cpp",
	".pas":   "pascal",
	".php":   "php",
	".pl":    "perl",
	".ps1":   "powershell",
	".py":    "python",
	".r":     "r",
	".rb":    "ruby",
	".rs":    "rust",
	".scala": "scala",
	".sol":   "solidity",
	".swift": "swift",
	".ts":    "typescript",
	".tsx":   "typescript",
	".zig":   "zig",
}

// sourceLanguage returns the language of a source file, or "" when rel is not one.
// Gradle build scripts (*.gradle.kts) configure a build; they are not Kotlin source.
func sourceLanguage(rel string) string {
	lower := strings.ToLower(path.Base(rel))
	if strings.HasSuffix(lower, ".gradle.kts") {
		return ""
	}
	return sourceExtensions[path.Ext(lower)]
}

// addGradleLanguages credits a Gradle manifest to java and/or kotlin only when its directory
// subtree holds source in that language. The manifest name alone proves neither.
func addGradleLanguages(files, gradleManifests []string, langEvidence map[string][]string) {
	if len(gradleManifests) == 0 {
		return
	}
	dirsWith := map[string]map[string]bool{"java": {}, "kotlin": {}}
	for _, rel := range files {
		dirs, ok := dirsWith[sourceLanguage(rel)]
		if !ok {
			continue
		}
		for dir := path.Dir(rel); !dirs[dir]; dir = path.Dir(dir) {
			dirs[dir] = true
			if dir == "." {
				break
			}
		}
	}
	for _, manifest := range gradleManifests {
		for lang, dirs := range dirsWith {
			if dirs[path.Dir(manifest)] {
				langEvidence[lang] = appendUnique(langEvidence[lang], manifest)
			}
		}
	}
}

// undetectedLanguages returns one boundary row per language that has source files but no
// language evidence, carrying the first path in sorted order as the sample.
func undetectedLanguages(files []string, langEvidence map[string][]string) []pathEvidence {
	sample := map[string]string{}
	for _, rel := range files {
		lang := sourceLanguage(rel)
		if lang == "" || len(langEvidence[lang]) > 0 {
			continue
		}
		if first, seen := sample[lang]; !seen || rel < first {
			sample[lang] = rel
		}
	}
	out := make([]pathEvidence, 0, len(sample))
	for lang, rel := range sample {
		out = append(out, pathEvidence{rel, undetectedLanguagePrefix + lang})
	}
	return out
}

// UndetectedLanguages lists, sorted, the language ids declared as seen but without a signal.
func UndetectedLanguages(doc Document) []string {
	var out []string
	for _, b := range doc.Tree.Boundaries {
		if lang, ok := strings.CutPrefix(b.Kind, undetectedLanguagePrefix); ok {
			out = append(out, lang)
		}
	}
	sort.Strings(out)
	return out
}
