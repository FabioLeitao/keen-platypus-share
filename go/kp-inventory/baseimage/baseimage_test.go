package baseimage

import (
	"fmt"
	"strings"
	"testing"
	"time"
)

var checkDay = time.Date(2026, 12, 30, 12, 0, 0, 0, time.UTC)

// render keeps expectations on one line per judged FROM.
func render(images []Image) string {
	var out []string
	for _, im := range images {
		out = append(out, fmt.Sprintf("%d %s %s %s %s", im.Line, im.Ref, im.Status, im.Release, im.EOL))
	}
	return strings.Join(out, "\n")
}

func TestCheck(t *testing.T) {
	digest := "@sha256:" + strings.Repeat("a", 64)
	cases := []struct{ name, dockerfile, want string }{
		{"eol", "FROM debian:buster-slim\n", "1 debian:buster-slim eol debian 10 2024-06-30"},
		{"negative control", "FROM debian:stable-slim\n", "1 debian:stable-slim supported debian stable "},
		{"supported release", "FROM debian:12.5\n", "1 debian:12.5 supported debian 12 2028-06-30"},
		{"minor release", "FROM alpine:3.19.1\n", "1 alpine:3.19.1 eol alpine 3.19 2025-11-01"},
		{"longest cycle", "FROM amazonlinux:2018.03.0\n", "1 amazonlinux:2018.03.0 eol amazonlinux 2018.03 2023-12-31"},
		{"no tag", "FROM ubuntu\n", "1 ubuntu supported ubuntu latest "},
		{"centos has no moving latest", "FROM centos\n", "1 centos unknown  "},
		{"centos prefixed tag", "FROM centos:centos7\n", "1 centos:centos7 eol centos 7 2024-06-30"},
		{"case, tab and crlf", "from\tdebian:buster as b\r\n", "1 debian:buster eol debian 10 2024-06-30"},
		{"byte order mark", "\ufeffFROM debian:buster\n", "1 debian:buster eol debian 10 2024-06-30"},
		{"platform", "FROM --platform=$BUILDPLATFORM debian:buster AS b\n", "1 debian:buster eol debian 10 2024-06-30"},
		{"tag and digest", "FROM debian:buster" + digest + "\n", "1 debian:buster" + digest + " eol debian 10 2024-06-30"},
		{"digest only", "FROM debian" + digest + "\n", "1 debian" + digest + " unknown  "},
		{"hub spellings", "FROM docker.io/library/debian:buster\nFROM library/debian:buster\nFROM arm64v8/debian:buster\n",
			"1 docker.io/library/debian:buster eol debian 10 2024-06-30\n2 library/debian:buster eol debian 10 2024-06-30\n3 arm64v8/debian:buster eol debian 10 2024-06-30"},
		{"mirror with port", "FROM mirror.test:5000/library/debian:buster\n", "1 mirror.test:5000/library/debian:buster eol debian 10 2024-06-30"},
		{"third-party namesake", "FROM example/debian:buster\n", "1 example/debian:buster unknown  "},
		{"official image on an EOL distro", "FROM python:3.8-slim-buster\nFROM golang:1.21-alpine3.18\n",
			"1 python:3.8-slim-buster eol debian 10 2024-06-30\n2 golang:1.21-alpine3.18 eol alpine 3.18 2025-05-09"},
		{"official image without distro", "FROM python:3.12\n", "1 python:3.12 unknown  "},
		{"scratch", "FROM scratch\n", ""},
		{"multi-stage", "FROM debian:buster AS Build\nRUN true\nFROM build AS test\nFROM alpine:3.25\nCOPY --from=build /a /a\n",
			"1 debian:buster eol debian 10 2024-06-30\n4 alpine:3.25 supported alpine 3.25 2028-11-01"},
		{"later stage name is not a reference", "FROM debian:buster\nFROM alpine:3.25 AS debian\n",
			"1 debian:buster eol debian 10 2024-06-30\n2 alpine:3.25 supported alpine 3.25 2028-11-01"},
		{"arg default", "ARG V=buster\nFROM debian:${V}-slim\n", "2 debian:buster-slim eol debian 10 2024-06-30"},
		{"arg chain and quotes", "ARG D=\"debian\" V='buster'\nARG I=$D:$V\nFROM $I\n", "3 debian:buster eol debian 10 2024-06-30"},
		{"arg fallback", "ARG V\nFROM debian:${V:-buster}\n", "2 debian:buster eol debian 10 2024-06-30"},
		{"arg without value", "ARG V\nFROM debian:$V\n", "2 debian:$V unknown  "},
		{"arg inside a stage is not global", "FROM alpine:3.25\nARG V=buster\nFROM debian:$V\n",
			"1 alpine:3.25 supported alpine 3.25 2028-11-01\n3 debian:$V unknown  "},
		{"unsupported expansion", "ARG V=buster\nFROM debian:${V%er}\n", "2 debian:${V%er} unknown  "},
		{"continuation", "FROM \\\n  # note\n  debian:buster\n", "1 debian:buster eol debian 10 2024-06-30"},
		{"continued RUN is not FROM", "FROM alpine:3.25\nRUN echo \\\nFROM debian:buster\n", "1 alpine:3.25 supported alpine 3.25 2028-11-01"},
		{"escape directive", "# escape=`\nFROM `\n debian:buster\n", "2 debian:buster eol debian 10 2024-06-30"},
		{"heredoc body is not FROM", "FROM alpine:3.25\nRUN cat <<EOF > x\nFROM debian:buster\nEOF\nFROM debian:12\n",
			"1 alpine:3.25 supported alpine 3.25 2028-11-01\n5 debian:12 supported debian 12 2028-06-30"},
		{"unterminated heredoc hides nothing", "FROM alpine:3.25\nRUN echo \"a <<EOF\"\nFROM debian:buster\n",
			"1 alpine:3.25 supported alpine 3.25 2028-11-01\n3 debian:buster eol debian 10 2024-06-30"},
		{"comment", "# FROM debian:buster\nFROM alpine:3.25\n", "2 alpine:3.25 supported alpine 3.25 2028-11-01"},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			if got := render(Check([]byte(tc.dockerfile), checkDay)); got != tc.want {
				t.Fatalf("\n got %q\nwant %q", got, tc.want)
			}
		})
	}
}

func TestCheck_eolStartsTheDayAfter(t *testing.T) {
	df := []byte("FROM debian:buster\n")
	last := time.Date(2024, 6, 30, 23, 59, 59, 0, time.UTC)
	if got := Check(df, last)[0].Status; got != Supported {
		t.Fatalf("on the last supported day: %s", got)
	}
	if got := Check(df, last.Add(time.Second))[0].Status; got != EOL {
		t.Fatalf("the day after: %s", got)
	}
}

func TestTable_everyRowHasSourceAndDate(t *testing.T) {
	if _, err := time.Parse(time.DateOnly, TableVerifiedAt()); err != nil {
		t.Fatal(err)
	}
	if len(table.Products) == 0 {
		t.Fatal("empty table")
	}
	for _, p := range table.Products {
		if !strings.HasPrefix(p.Source, "https://") || !strings.HasPrefix(p.Official, "https://") {
			t.Fatalf("%s: source %q official %q", p.Distro, p.Source, p.Official)
		}
		if _, err := time.Parse(time.RFC3339, p.SourceLastModified); err != nil {
			t.Fatalf("%s: %v", p.Distro, err)
		}
		if len(p.Cycles) == 0 {
			t.Fatalf("%s: no cycles", p.Distro)
		}
		for _, c := range p.Cycles {
			if _, err := time.Parse(time.DateOnly, c.EOL); err != nil || c.Cycle == "" {
				t.Fatalf("%s %q: %v", p.Distro, c.Cycle, err)
			}
		}
	}
}

// The limit is checked with an injected clock: a test on the real clock would turn a green
// commit red on a calendar day. The receipt carries the warning at run time instead.
func TestTableStale(t *testing.T) {
	verified, err := time.Parse(time.DateOnly, TableVerifiedAt())
	if err != nil {
		t.Fatal(err)
	}
	limit := verified.AddDate(0, 0, MaxTableAgeDays)
	if TableStale(limit) {
		t.Fatal("stale on the limit day")
	}
	if !TableStale(limit.AddDate(0, 0, 1)) {
		t.Fatal("not stale past the limit")
	}
}
