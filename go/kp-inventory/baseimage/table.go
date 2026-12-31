// Package baseimage judges Dockerfile base images against a versioned end-of-life table (#443).
// It reads bytes it is given and an embedded table: no network, no image pull, no subprocess.
package baseimage

import (
	_ "embed"
	"encoding/json"
	"time"
)

// MaxTableAgeDays is how long the table is trusted without a new check against its sources.
const MaxTableAgeDays = 180

//go:embed eol_table.json
var tableJSON []byte

type eolTable struct {
	VerifiedAt string    `json:"verified_at"`
	Products   []product `json:"products"`
}

type product struct {
	Distro             string  `json:"distro"`
	Source             string  `json:"source"`
	SourceLastModified string  `json:"source_last_modified"`
	Official           string  `json:"official"`
	Cycles             []cycle `json:"cycles"`
}

type cycle struct {
	Cycle    string `json:"cycle"`
	Codename string `json:"codename"`
	EOL      string `json:"eol"`
}

var table = mustLoadTable()

func mustLoadTable() eolTable {
	var t eolTable
	if err := json.Unmarshal(tableJSON, &t); err != nil {
		panic("baseimage: embedded eol_table.json: " + err.Error())
	}
	return t
}

// TableVerifiedAt is the day (YYYY-MM-DD) the table was last checked against its sources.
func TableVerifiedAt() string { return table.VerifiedAt }

// TableStale reports whether the table is older than MaxTableAgeDays at the given time.
func TableStale(at time.Time) bool {
	return at.UTC().Format(time.DateOnly) > addDays(table.VerifiedAt, MaxTableAgeDays)
}

func addDays(day string, n int) string {
	t, err := time.Parse(time.DateOnly, day)
	if err != nil {
		return ""
	}
	return t.AddDate(0, 0, n).Format(time.DateOnly)
}
