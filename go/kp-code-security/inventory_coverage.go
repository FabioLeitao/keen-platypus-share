package kpcodesecurity

import (
	"fmt"
	"strings"
	"time"

	kpinventory "github.com/DataBoar/keen-platypus/go/kp-inventory"
	"github.com/DataBoar/keen-platypus/go/kp-inventory/baseimage"
	"github.com/DataBoar/keen-platypus/go/kpmodule"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

// attachInventoryCoverage records what the inventory saw and no adapter can vouch for:
// end-of-life base images (#443) and languages without a signal (#442).
func attachInventoryCoverage(receipt *kpreceipt.RunReceipt, root string, doc kpinventory.Document) error {
	at, err := time.Parse(time.RFC3339, receipt.Timings.FinishedAt)
	if err != nil {
		return fmt.Errorf("kp-code-security: timings.finished_at: %w", err)
	}
	if row := baseImageRow(root, doc, at); row != nil {
		receipt.Tools = append(receipt.Tools, *row)
	}
	if langs := kpinventory.UndetectedLanguages(doc); len(langs) > 0 {
		receipt.Tools = append(receipt.Tools, kpreceipt.ToolRecord{
			Name:           kpreceipt.ToolLanguageCoverage,
			Coverage:       kpreceipt.CoverageNotApplicable,
			CoverageReason: joinReason("source seen by extension, no inventory signal: ", ", ", langs),
		})
	}
	return nil
}

// baseImageRow judges every FROM in the inventoried Dockerfiles. An end-of-life image yields
// not_run, which keeps Verdict() from clean: no adapter scans the image, and a scan of an
// unsupported distro would rest on incomplete advisory data anyway. An image the table cannot
// judge, or a stale table, is declared without changing the verdict. Nil means nothing to say.
func baseImageRow(root string, doc kpinventory.Document, at time.Time) *kpreceipt.ToolRecord {
	var eol, unknown []string
	dockerfiles := 0
	for _, item := range doc.Tree.IAC {
		if item.Kind != "dockerfile" {
			continue
		}
		dockerfiles++
		body, ok := kpinventory.ReadTextFile(root, item.Path)
		if !ok {
			unknown = append(unknown, shorten(item.Path, 70)+" (unreadable)")
			continue
		}
		for _, im := range baseimage.Check(body, at) {
			where := fmt.Sprintf("%s:%d %s", shorten(item.Path, 70), im.Line, shorten(im.Ref, 60))
			switch im.Status {
			case baseimage.EOL:
				eol = append(eol, fmt.Sprintf("%s (%s, EOL %s)", where, im.Release, im.EOL))
			case baseimage.Unknown:
				unknown = append(unknown, where)
			}
		}
	}
	row := &kpreceipt.ToolRecord{
		Name:     kpreceipt.ToolBaseImageEOL,
		Version:  baseimage.TableVerifiedAt(),
		Coverage: kpreceipt.CoverageNotApplicable,
		Module:   string(kpmodule.IaC),
	}
	switch {
	case len(eol) > 0:
		row.Coverage = kpreceipt.CoverageNotRun
		row.CoverageReason = joinReason("advisory data may be incomplete: base image EOL: ", "; ", eol)
	case dockerfiles > 0 && baseimage.TableStale(at):
		row.CoverageReason = fmt.Sprintf("EOL table checked on %s is older than %d days; %d base images not judged",
			baseimage.TableVerifiedAt(), baseimage.MaxTableAgeDays, len(unknown))
	case len(unknown) > 0:
		row.CoverageReason = joinReason("base image support not judged: ", "; ", unknown)
	default:
		return nil
	}
	return row
}

// shorten makes repository text printable ASCII and keeps its end, the part that identifies
// a path or a tag.
func shorten(s string, max int) string {
	s = strings.Map(func(r rune) rune {
		if r < 0x20 || r > 0x7e {
			return '?'
		}
		return r
	}, s)
	if len(s) > max {
		s = "..." + s[len(s)-max+3:]
	}
	return s
}

// joinReason lists as many items as fit in coverage_reason and says how many were left out.
func joinReason(prefix, sep string, items []string) string {
	const roomForCount = len("; +1000000 more")
	out := prefix
	for i, item := range items {
		next := item
		if i > 0 {
			next = sep + item
		}
		if i > 0 && len(out)+len(next)+roomForCount > kpreceipt.MaxLenCoverageReason {
			return fmt.Sprintf("%s; +%d more", out, len(items)-i)
		}
		out += next
	}
	return out
}
