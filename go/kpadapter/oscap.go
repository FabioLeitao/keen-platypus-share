package kpadapter

import (
	"bytes"
	"context"
	"encoding/xml"
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strings"

	kpinventory "github.com/DataBoar/keen-platypus/go/kp-inventory"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

// OscapToolName is the adapter id for an XCCDF evaluation.
const OscapToolName = "oscap"

// DefaultSCAPContentDir is the scap-security-guide location on Debian and Fedora.
const DefaultSCAPContentDir = "/usr/share/xml/scap/ssg/content"

const oscapProfileMissingReason = "oscap not configured: set KP_OSCAP_PROFILE"

const oscapContentMissingReason = "oscap not configured: SCAP content missing (scap-security-guide or KP_OSCAP_CONTENT)"

const oscapReportMissingReason = "oscap report missing rule results"

var oscapProfilePattern = regexp.MustCompile(`^[A-Za-z0-9_.:-]{1,128}$`)

// OscapAdapter runs oscap xccdf eval. A missing profile or SCAP file is
// not_configured. Tests inject ToolExec and do not require the oscap binary.
type OscapAdapter struct {
	HeadSHA     string
	Exec        ToolExec
	Profile     string
	ContentPath string
	Enabled     bool
	ScanScope   kpinventory.ScanScope
}

func (a *OscapAdapter) Name() string { return OscapToolName }

func (a *OscapAdapter) Run(ctx context.Context, root string, entry kpinventory.ToolPlanEntry, binPath string) (Result, error) {
	if len(entry.SignalIDs) == 0 || !a.hostPostureEnabled() {
		return Result{Coverage: kpreceipt.CoverageNotApplicable}, nil
	}
	profile, contentFile, reason := a.resolveOscap()
	if reason != "" {
		return Result{Coverage: kpreceipt.CoverageNotConfigured, CoverageReason: reason}, nil
	}
	args := []string{"xccdf", "eval", "--profile", profile, contentFile}
	execFn := toolExecOrDefault(a.Exec, nil)
	stdout, _, code, runErr := execFn(ctx, binPath, args, root)
	if runErr != nil {
		return Result{Coverage: kpreceipt.CoverageFailed}, runErr
	}
	if scannerFailedExit(code) {
		return Result{Coverage: kpreceipt.CoverageFailed}, nil
	}
	findings, err := decodeOscapFindings(stdout, adapterHeadSHA(a.HeadSHA))
	if err != nil {
		return Result{Coverage: kpreceipt.CoverageFailed, CoverageReason: oscapReportMissingReason}, err
	}
	version := toolVersion(ctx, binPath, []string{"--version"}, execFn, nil)
	return Result{Coverage: kpreceipt.CoverageCompleted, Findings: findings, Version: version}, nil
}

func (a *OscapAdapter) hostPostureEnabled() bool {
	return a.Enabled || os.Getenv("KP_HOST_POSTURE") == "1"
}

func (a *OscapAdapter) resolveOscap() (profile, contentFile, reason string) {
	profile = strings.TrimSpace(a.Profile)
	if profile == "" {
		profile = strings.TrimSpace(os.Getenv("KP_OSCAP_PROFILE"))
	}
	if profile == "" || !oscapProfilePattern.MatchString(profile) {
		return "", "", oscapProfileMissingReason
	}
	content := strings.TrimSpace(a.ContentPath)
	if content == "" {
		content = strings.TrimSpace(os.Getenv("KP_OSCAP_CONTENT"))
	}
	if content == "" {
		content = DefaultSCAPContentDir
	}
	content, err := absOperatorPath(content)
	if err != nil {
		return "", "", oscapContentMissingReason
	}
	file, err := resolveSCAPFile(content)
	if err != nil || file == "" {
		return "", "", oscapContentMissingReason
	}
	return profile, file, ""
}

func absOperatorPath(path string) (string, error) {
	path = filepath.Clean(strings.TrimSpace(path))
	if path == "" || !filepath.IsAbs(path) {
		return "", fmt.Errorf("oscap content path must be absolute")
	}
	return path, nil
}

func resolveSCAPFile(path string) (string, error) {
	path, err := absOperatorPath(path)
	if err != nil {
		return "", err
	}
	st, err := os.Stat(path) //#nosec G703 -- path is KP_OSCAP_CONTENT or DefaultSCAPContentDir after absOperatorPath; not taken from the scan target
	if err != nil {
		return "", err
	}
	if !st.IsDir() {
		return path, nil
	}
	entries, err := os.ReadDir(path) //#nosec G703 -- same absolute operator path as the Stat above; not taken from the scan target
	if err != nil {
		return "", err
	}
	var datastreams []string
	for _, e := range entries {
		if e.IsDir() {
			continue
		}
		name := e.Name()
		if !strings.HasSuffix(strings.ToLower(name), "-ds.xml") {
			continue
		}
		datastreams = append(datastreams, filepath.Join(path, name))
	}
	sort.Strings(datastreams)
	if len(datastreams) == 0 {
		return "", os.ErrNotExist
	}
	return datastreams[0], nil
}

func decodeOscapFindings(stdout []byte, snapshotSHA string) ([]kpreceipt.Finding, error) {
	if bytes.Contains(stdout, []byte("rule-result")) {
		return decodeOscapXML(stdout, snapshotSHA)
	}
	return decodeOscapText(stdout, snapshotSHA)
}

func decodeOscapText(stdout []byte, snapshotSHA string) ([]kpreceipt.Finding, error) {
	rule := ""
	sawResult := false
	var findings []kpreceipt.Finding
	for _, line := range strings.Split(string(stdout), "\n") {
		fields := strings.Fields(line)
		if len(fields) < 2 {
			continue
		}
		switch fields[0] {
		case "Rule":
			rule = fields[1]
		case "Result":
			sawResult = true
			if strings.EqualFold(fields[1], "fail") && rule != "" {
				findings = append(findings, oscapFinding(rule, snapshotSHA))
			}
			rule = ""
		}
	}
	if !sawResult {
		return nil, fmt.Errorf("kp-adapter: %s", oscapReportMissingReason)
	}
	return findings, nil
}

func decodeOscapXML(stdout []byte, snapshotSHA string) ([]kpreceipt.Finding, error) {
	dec := xml.NewDecoder(bytes.NewReader(stdout))
	var idref string
	inRule := false
	wantResult := false
	sawRule := false
	var findings []kpreceipt.Finding
	for {
		tok, err := dec.Token()
		if err != nil {
			break
		}
		switch el := tok.(type) {
		case xml.StartElement:
			if el.Name.Local == "rule-result" {
				inRule = true
				sawRule = true
				idref = ""
				for _, a := range el.Attr {
					if a.Name.Local == "idref" {
						idref = a.Value
					}
				}
			} else if inRule && el.Name.Local == "result" {
				wantResult = true
			}
		case xml.EndElement:
			if el.Name.Local == "rule-result" {
				inRule = false
			}
		case xml.CharData:
			if wantResult {
				if strings.EqualFold(strings.TrimSpace(string(el)), "fail") && idref != "" {
					findings = append(findings, oscapFinding(idref, snapshotSHA))
				}
				wantResult = false
			}
		}
	}
	if !sawRule {
		return nil, fmt.Errorf("kp-adapter: %s", oscapReportMissingReason)
	}
	return findings, nil
}

func oscapFinding(ruleID, snapshotSHA string) kpreceipt.Finding {
	return kpreceipt.Finding{
		RuleID:         ruleID,
		Tool:           OscapToolName,
		Location:       kpreceipt.Location{Path: "oscap-xccdf", StartLine: 1, EndLine: 1, SnapshotSHA: snapshotSHA},
		ToolSeverity:   "high",
		CandidateState: kpreceipt.CandidateSuspected,
	}
}
