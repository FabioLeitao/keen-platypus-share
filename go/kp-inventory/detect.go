package kpinventory

import (
	"path/filepath"
	"regexp"
	"sort"
	"strings"
)

type pathEvidence struct {
	path string
	kind string
}

var (
	reDepNext  = mustRE2(`"next"\s*:`)
	reDepReact = mustRE2(`"react"\s*:`)
)

func mustRE2(pattern string) *regexp.Regexp {
	re, err := CompileRE2(pattern)
	if err != nil {
		panic(err)
	}
	return re
}

func detectFromWalk(root string, report WalkReport) (tree TreeSection, signals []Signal) {
	var manifests []pathEvidence
	var lockfiles []pathEvidence
	var builds []pathEvidence
	var iac []pathEvidence
	var ci []pathEvidence
	var boundaries []pathEvidence
	var dataFiles []pathEvidence
	var gradleManifests []string
	langEvidence := map[string][]string{}
	frameworkHits := map[string][]FrameworkEvidence{}

	for _, rel := range report.Files {
		base := filepath.Base(rel)
		lower := strings.ToLower(base)
		switch base {
		case "go.mod":
			manifests = append(manifests, pathEvidence{rel, "go_mod"})
			langEvidence["go"] = appendUnique(langEvidence["go"], rel)
		case "go.sum":
			lockfiles = append(lockfiles, pathEvidence{rel, "go_sum"})
		case "pyproject.toml":
			manifests = append(manifests, pathEvidence{rel, "pyproject"})
			langEvidence["python"] = appendUnique(langEvidence["python"], rel)
		case "requirements.txt", "requirements.in":
			kind := "requirements"
			if base == "requirements.in" {
				kind = "requirements_in"
			}
			manifests = append(manifests, pathEvidence{rel, kind})
			langEvidence["python"] = appendUnique(langEvidence["python"], rel)
		case "poetry.lock":
			lockfiles = append(lockfiles, pathEvidence{rel, "poetry_lock"})
		case "uv.lock":
			lockfiles = append(lockfiles, pathEvidence{rel, "uv_lock"})
		case "Pipfile":
			manifests = append(manifests, pathEvidence{rel, "pipfile"})
			langEvidence["python"] = appendUnique(langEvidence["python"], rel)
		case "package.json":
			manifests = append(manifests, pathEvidence{rel, "package_json"})
			langEvidence["javascript"] = appendUnique(langEvidence["javascript"], rel)
			sniffPackageJSONFrameworks(root, rel, frameworkHits)
		case "package-lock.json":
			lockfiles = append(lockfiles, pathEvidence{rel, "package_lock"})
		case "yarn.lock":
			lockfiles = append(lockfiles, pathEvidence{rel, "yarn_lock"})
		case "pnpm-lock.yaml":
			lockfiles = append(lockfiles, pathEvidence{rel, "pnpm_lock"})
		case "tsconfig.json":
			manifests = append(manifests, pathEvidence{rel, "tsconfig"})
			langEvidence["typescript"] = appendUnique(langEvidence["typescript"], rel)
		case "pom.xml":
			manifests = append(manifests, pathEvidence{rel, "pom_xml"})
			builds = append(builds, pathEvidence{rel, "maven"})
			langEvidence["java"] = appendUnique(langEvidence["java"], rel)
		case "build.gradle", "build.gradle.kts", "settings.gradle", "settings.gradle.kts":
			kind := "gradle"
			if strings.HasSuffix(base, ".kts") {
				kind = "gradle_kts"
			}
			manifests = append(manifests, pathEvidence{rel, kind})
			builds = append(builds, pathEvidence{rel, "gradle"})
			gradleManifests = append(gradleManifests, rel)
		case "deps.edn":
			manifests = append(manifests, pathEvidence{rel, "deps_edn"})
			builds = append(builds, pathEvidence{rel, "clojure_cli"})
			langEvidence["clojure"] = appendUnique(langEvidence["clojure"], rel)
		case "project.clj":
			manifests = append(manifests, pathEvidence{rel, "project_clj"})
			builds = append(builds, pathEvidence{rel, "leiningen"})
			langEvidence["clojure"] = appendUnique(langEvidence["clojure"], rel)
		case "bb.edn":
			manifests = append(manifests, pathEvidence{rel, "bb_edn"})
			langEvidence["clojure"] = appendUnique(langEvidence["clojure"], rel)
		case "shadow-cljs.edn":
			manifests = append(manifests, pathEvidence{rel, "shadow_cljs_edn"})
			langEvidence["clojure"] = appendUnique(langEvidence["clojure"], rel)
		case "Cargo.toml":
			manifests = append(manifests, pathEvidence{rel, "cargo_toml"})
			builds = append(builds, pathEvidence{rel, "cargo"})
			langEvidence["rust"] = appendUnique(langEvidence["rust"], rel)
		case "Cargo.lock":
			lockfiles = append(lockfiles, pathEvidence{rel, "cargo_lock"})
		case "Dockerfile":
			iac = append(iac, pathEvidence{rel, "dockerfile"})
		case "docker-compose.yml", "docker-compose.yaml", "compose.yml", "compose.yaml":
			iac = append(iac, pathEvidence{rel, "compose"})
		case "Jenkinsfile":
			ci = append(ci, pathEvidence{rel, "jenkins"})
		case ".gitlab-ci.yml":
			ci = append(ci, pathEvidence{rel, "gitlab_ci"})
		case "Makefile", "makefile", "GNUmakefile":
			builds = append(builds, pathEvidence{rel, "makefile"})
		case "Chart.yaml":
			iac = append(iac, pathEvidence{rel, "helm"})
		}
		if isDockerfileName(lower) {
			if base != "Dockerfile" {
				iac = append(iac, pathEvidence{rel, "dockerfile"})
			}
		}
		if strings.HasSuffix(lower, ".tf") {
			iac = append(iac, pathEvidence{rel, "terraform"})
		}
		if strings.HasPrefix(rel, ".github/workflows/") && (strings.HasSuffix(lower, ".yml") || strings.HasSuffix(lower, ".yaml")) {
			ci = append(ci, pathEvidence{rel, "github_actions"})
		}
		if strings.HasPrefix(rel, "k8s/") && (strings.HasSuffix(lower, ".yaml") || strings.HasSuffix(lower, ".yml")) {
			iac = append(iac, pathEvidence{rel, "kubernetes"})
		}
		if strings.HasSuffix(lower, ".sh") || strings.HasSuffix(lower, ".bash") {
			langEvidence["shell"] = appendUnique(langEvidence["shell"], rel)
		}
		if strings.HasSuffix(rel, "_generated.go") {
			boundaries = append(boundaries, pathEvidence{rel, "generated"})
		}
		if kind := dataCandidateKind(rel); kind != "" {
			dataFiles = append(dataFiles, pathEvidence{rel, kind})
		}
	}
	for _, dir := range report.BoundaryDirs {
		kind := boundaryDirKind(dir)
		boundaries = append(boundaries, pathEvidence{dir, kind})
	}
	addGradleLanguages(report.Files, gradleManifests, langEvidence)
	boundaries = append(boundaries, undetectedLanguages(report.Files, langEvidence)...)

	tree = TreeSection{
		RootLabel:    ".",
		Languages:    languagesFromEvidence(langEvidence),
		Manifests:    evidencesToManifests(manifests),
		Lockfiles:    evidencesToManifests(lockfiles),
		Frameworks:   frameworksFromHits(frameworkHits),
		BuildSystems: evidencesToManifests(builds),
		IAC:          evidencesToManifests(iac),
		CI:           evidencesToManifests(ci),
		DataFiles:    evidencesToManifests(dataFiles),
		Boundaries:   evidencesToManifests(boundaries),
		Scan: ScanSection{
			FilesSeen:         report.Stats.FilesSeen,
			DirsSeen:          report.Stats.DirsSeen,
			BytesRead:         report.Stats.BytesRead,
			Truncated:         report.Stats.Truncated,
			TruncationReasons: report.Stats.TruncationReasons,
		},
	}
	signals = buildSignals(tree)
	sortSignals(signals)
	return tree, signals
}

// isDockerfileName takes a lowercase base name: Dockerfile, app.dockerfile or Dockerfile.prod.
// Dockerfile.dockerignore is the per-Dockerfile ignore list, not a build file.
func isDockerfileName(lower string) bool {
	return lower == "dockerfile" || strings.HasSuffix(lower, ".dockerfile") ||
		strings.HasPrefix(lower, "dockerfile.") && lower != "dockerfile.dockerignore"
}

func sniffPackageJSONFrameworks(root, rel string, hits map[string][]FrameworkEvidence) {
	body, ok := readSniffUTF8(root, rel)
	if !ok {
		return
	}
	text := string(body)
	if reDepNext.MatchString(text) {
		appendFrameworkHit(hits, "nextjs", rel, "next")
	}
	if reDepReact.MatchString(text) {
		appendFrameworkHit(hits, "react", rel, "react")
	}
}

func appendFrameworkHit(hits map[string][]FrameworkEvidence, id, path, match string) {
	for _, ev := range hits[id] {
		if ev.Path == path && ev.Match == match {
			return
		}
	}
	hits[id] = append(hits[id], FrameworkEvidence{Path: path, Match: match})
}

func frameworksFromHits(hits map[string][]FrameworkEvidence) []FrameworkEntry {
	if len(hits) == 0 {
		return nil
	}
	var ids []string
	for id := range hits {
		ids = append(ids, id)
	}
	sort.Strings(ids)
	out := make([]FrameworkEntry, 0, len(ids))
	for _, id := range ids {
		ev := append([]FrameworkEvidence{}, hits[id]...)
		sort.Slice(ev, func(i, j int) bool {
			if ev[i].Path != ev[j].Path {
				return ev[i].Path < ev[j].Path
			}
			return ev[i].Match < ev[j].Match
		})
		out = append(out, FrameworkEntry{ID: id, Evidence: ev})
	}
	return out
}

func boundaryDirKind(rel string) string {
	switch filepath.Base(rel) {
	case "vendor":
		return "vendor"
	case "node_modules":
		return "node_modules"
	case ".git":
		return "git_metadata"
	default:
		return "boundary"
	}
}

func languagesFromEvidence(byLang map[string][]string) []LanguageEntry {
	var ids []string
	for id := range byLang {
		ids = append(ids, id)
	}
	sort.Strings(ids)
	out := make([]LanguageEntry, 0, len(ids))
	for _, id := range ids {
		paths := append([]string{}, byLang[id]...)
		sort.Strings(paths)
		ev := make([]Evidence, 0, len(paths))
		for _, p := range paths {
			kind := "manifest"
			if id == "shell" {
				kind = "script"
			}
			ev = append(ev, Evidence{Path: p, Kind: kind})
		}
		out = append(out, LanguageEntry{ID: id, Evidence: ev})
	}
	return out
}

func evidencesToManifests(in []pathEvidence) []Evidence {
	sort.Slice(in, func(i, j int) bool {
		if in[i].path != in[j].path {
			return in[i].path < in[j].path
		}
		return in[i].kind < in[j].kind
	})
	// Deduplicate same path+kind.
	var out []Evidence
	for _, e := range in {
		if len(out) > 0 {
			last := out[len(out)-1]
			if last.Path == e.path && last.Kind == e.kind {
				continue
			}
		}
		out = append(out, Evidence{Path: e.path, Kind: e.kind})
	}
	if len(out) == 0 {
		return []Evidence{}
	}
	return out
}

func buildSignals(tree TreeSection) []Signal {
	var signals []Signal
	add := func(id, category string, paths []string) {
		if len(paths) == 0 {
			return
		}
		sort.Strings(paths)
		signals = append(signals, Signal{ID: id, Category: category, Paths: paths})
	}
	for _, lang := range tree.Languages {
		var paths []string
		for _, ev := range lang.Evidence {
			paths = append(paths, ev.Path)
		}
		add("lang."+lang.ID, "language", paths)
	}
	for _, m := range tree.Manifests {
		id := "manifest." + strings.ReplaceAll(m.Kind, "_", ".")
		add(id, "manifest", []string{m.Path})
	}
	for _, l := range tree.Lockfiles {
		id := "lockfile." + strings.ReplaceAll(l.Kind, "_", ".")
		add(id, "lockfile", []string{l.Path})
	}
	for _, f := range tree.Frameworks {
		var paths []string
		for _, ev := range f.Evidence {
			paths = append(paths, ev.Path)
		}
		add("framework."+f.ID, "framework", paths)
	}
	for _, b := range tree.BuildSystems {
		add("build."+b.Kind, "build", []string{b.Path})
	}
	for _, item := range tree.IAC {
		add("iac."+item.Kind, "iac", []string{item.Path})
	}
	for _, item := range tree.CI {
		add("ci."+item.Kind, "ci", []string{item.Path})
	}
	dataByKind := map[string][]string{}
	for _, item := range tree.DataFiles {
		dataByKind[item.Kind] = appendUnique(dataByKind[item.Kind], item.Path)
	}
	var dataKinds []string
	for kind := range dataByKind {
		dataKinds = append(dataKinds, kind)
	}
	sort.Strings(dataKinds)
	for _, kind := range dataKinds {
		add("data."+kind, "data", dataByKind[kind])
	}
	for _, b := range tree.Boundaries {
		if strings.HasPrefix(b.Kind, undetectedLanguagePrefix) {
			continue
		}
		add("boundary."+b.Kind, "boundary", []string{b.Path})
	}
	return signals
}

func sortSignals(signals []Signal) {
	sort.Slice(signals, func(i, j int) bool {
		return signals[i].ID < signals[j].ID
	})
	for i := range signals {
		sort.Strings(signals[i].Paths)
	}
}

func appendUnique(ss []string, v string) []string {
	for _, s := range ss {
		if s == v {
			return ss
		}
	}
	return append(ss, v)
}

var nonGitEnvDirNames = []string{".venv", "venv", "node_modules", ".git", "vendor"}

func isPruneDir(name string) bool {
	for _, d := range nonGitEnvDirNames {
		if name == d {
			return true
		}
	}
	return false
}
