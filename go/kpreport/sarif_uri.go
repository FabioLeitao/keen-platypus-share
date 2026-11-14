package kpreport

import (
	"net/url"
	"strings"
)

const sarifSrcRootBaseID = "%SRCROOT%"

func sarifArtifactURI(repoRelativePath string) string {
	path := strings.TrimPrefix(repoRelativePath, "/")
	path = strings.ReplaceAll(path, "\\", "/")
	if path == "" {
		return ""
	}
	segs := strings.Split(path, "/")
	for i, seg := range segs {
		// PathEscape leaves ':' unescaped; SARIF artifact URIs encode it per segment.
		segs[i] = strings.ReplaceAll(url.PathEscape(seg), ":", "%3A")
	}
	return strings.Join(segs, "/")
}
