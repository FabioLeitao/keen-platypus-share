package baseimage

import (
	"regexp"
	"strings"
	"time"
)

// Status is what the table can say about one base image.
type Status string

const (
	// EOL means free public security support ended before the check time.
	EOL Status = "eol"
	// Supported means a release still in support, or a moving tag such as debian:stable.
	Supported Status = "supported"
	// Unknown means the table cannot judge the reference. It is never evidence of support.
	Unknown Status = "unknown"
)

// Image is one FROM that names an external image. scratch and earlier stages are not listed.
type Image struct {
	// Ref is the image after ARG expansion, or as written when an ARG has no known value.
	Ref    string
	Line   int
	Status Status
	// Release is "<distro> <cycle or moving tag>", empty when Unknown.
	Release string
	// EOL is the last supported day (YYYY-MM-DD), empty for Unknown and moving tags.
	EOL string
}

// Check judges every FROM in a Dockerfile, in file order.
func Check(dockerfile []byte, at time.Time) []Image {
	var out []Image
	args := map[string]string{}
	stages := map[string]bool{}
	inStage := false
	for _, ins := range parseInstructions(string(dockerfile)) {
		switch ins.name {
		case "ARG":
			// Only an ARG before the first FROM is visible to FROM.
			if !inStage {
				declareArgs(args, ins.words)
			}
		case "FROM":
			inStage = true
			ref, stage := fromOperands(ins.words)
			expanded, resolved := expand(unquote(ref), args)
			isStage := resolved && stages[strings.ToLower(expanded)]
			if stage != "" {
				stages[strings.ToLower(stage)] = true
			}
			if isStage || resolved && expanded == "scratch" {
				continue
			}
			im := Image{Ref: expanded, Line: ins.line, Status: Unknown}
			if resolved {
				im.Status, im.Release, im.EOL = judge(expanded, at)
			}
			out = append(out, im)
		}
	}
	return out
}

// fromOperands parses `[--flag=value ...] image [AS name]`.
func fromOperands(words []string) (ref, stage string) {
	for len(words) > 0 && strings.HasPrefix(words[0], "--") {
		words = words[1:]
	}
	if len(words) == 0 {
		return "", ""
	}
	if len(words) >= 3 && strings.EqualFold(words[1], "AS") {
		stage = words[2]
	}
	return words[0], stage
}

func declareArgs(args map[string]string, words []string) {
	for _, w := range words {
		name, val, hasDefault := strings.Cut(w, "=")
		if !hasDefault {
			continue
		}
		if v, ok := expand(unquote(val), args); ok {
			args[name] = v
		} else {
			delete(args, name)
		}
	}
}

func unquote(s string) string {
	if len(s) >= 2 && (s[0] == '"' || s[0] == '\'') && s[len(s)-1] == s[0] {
		return s[1 : len(s)-1]
	}
	return s
}

var reVar = regexp.MustCompile(`\$(?:([A-Za-z_]\w*)|\{([A-Za-z_]\w*)(?::?-([^{}$]*))?\})`)

// expand resolves $V, ${V}, ${V-default} and ${V:-default}. Any other form, or a variable with
// no value, returns the text as written and false: the image is then Unknown, not guessed.
func expand(s string, args map[string]string) (string, bool) {
	ok := true
	out := reVar.ReplaceAllStringFunc(s, func(m string) string {
		g := reVar.FindStringSubmatch(m)
		if v := args[g[1]+g[2]]; v != "" {
			return v
		}
		if g[3] == "" {
			ok = false
		}
		return g[3]
	})
	if !ok || strings.Contains(out, "$") {
		return s, false
	}
	return out, true
}

// movingTags follow the current release, so they never age into EOL. A distro whose "latest"
// is frozen (centos) has no entry. debian:oldstable is left Unknown: it moves into EOL.
var movingTags = map[string][]string{
	"almalinux":   {"latest"},
	"alpine":      {"latest", "edge", "3"},
	"amazonlinux": {"latest"},
	"debian":      {"latest", "stable", "testing", "unstable", "sid", "experimental"},
	"fedora":      {"latest", "rawhide"},
	"rockylinux":  {"latest"},
	"ubuntu":      {"latest", "rolling", "devel"},
}

func judge(ref string, at time.Time) (Status, string, string) {
	name, tag := splitRef(ref)
	image, official := officialImage(name)
	if !official || tag == "" {
		return Unknown, "", ""
	}
	parts := strings.Split(tag, "-")
	for _, p := range table.Products {
		if p.Distro != image {
			continue
		}
		for _, moving := range movingTags[image] {
			if parts[0] == moving {
				return Supported, image + " " + moving, ""
			}
		}
		return p.judgeRelease(strings.TrimPrefix(parts[0], image), at)
	}
	// Another official image names its distro in the tag: python:3.8-slim-buster, golang:1-alpine3.18.
	for _, part := range parts {
		for _, p := range table.Products {
			release := part
			if p.Distro == "alpine" {
				v, ok := strings.CutPrefix(part, "alpine")
				if !ok {
					continue
				}
				release = v
			} else if !p.hasCodename(part) {
				continue
			}
			if st, rel, eol := p.judgeRelease(release, at); st != Unknown {
				return st, rel, eol
			}
		}
	}
	return Unknown, "", ""
}

func (p product) hasCodename(s string) bool {
	for _, c := range p.Cycles {
		if s != "" && c.Codename == s {
			return true
		}
	}
	return false
}

// judgeRelease matches a codename or the longest dotted prefix of a version (3.19.1 -> 3.19).
func (p product) judgeRelease(release string, at time.Time) (Status, string, string) {
	for release != "" {
		for _, c := range p.Cycles {
			if c.Cycle != release && c.Codename != release {
				continue
			}
			status := Supported
			if at.UTC().Format(time.DateOnly) > c.EOL {
				status = EOL
			}
			return status, p.Distro + " " + c.Cycle, c.EOL
		}
		cut := strings.LastIndexByte(release, '.')
		if cut < 0 {
			break
		}
		release = release[:cut]
	}
	return Unknown, "", ""
}

// splitRef separates name and tag. A digest without a tag has an empty tag: the digest alone
// does not say which release it is.
func splitRef(ref string) (name, tag string) {
	name, _, pinned := strings.Cut(ref, "@")
	if i := strings.LastIndexByte(name, ':'); i > strings.LastIndexByte(name, '/') {
		return name[:i], name[i+1:]
	}
	if pinned {
		return name, ""
	}
	return name, "latest"
}

// vendorImages are the distributions' own repositories outside the Docker Official Images.
var vendorImages = map[string]string{
	"almalinux/almalinux":                    "almalinux",
	"rockylinux/rockylinux":                  "rockylinux",
	"public.ecr.aws/amazonlinux/amazonlinux": "amazonlinux",
	"quay.io/centos/centos":                  "centos",
	"quay.io/fedora/fedora":                  "fedora",
	"registry.fedoraproject.org/fedora":      "fedora",
}

// officialImage returns the short name of a Docker Official Image, or of a distribution's own
// image. A namesake under someone else's namespace is not official: its content is unknown.
func officialImage(name string) (string, bool) {
	host, rest, hasPath := strings.Cut(name, "/")
	if hasPath && (host == "docker.io" || host == "index.docker.io" || host == "registry-1.docker.io") {
		name = rest
		host, rest, hasPath = strings.Cut(name, "/")
	}
	if short, ok := vendorImages[name]; ok {
		return short, true
	}
	if !hasPath {
		return name, true
	}
	if i := strings.LastIndex(name, "library/"); i == 0 || i > 0 && name[i-1] == '/' {
		short := name[i+len("library/"):]
		return short, !strings.Contains(short, "/")
	}
	switch host {
	case "amd64", "arm32v5", "arm32v6", "arm32v7", "arm64v8", "i386", "mips64le", "ppc64le", "riscv64", "s390x":
		return rest, !strings.Contains(rest, "/")
	}
	return "", false
}
