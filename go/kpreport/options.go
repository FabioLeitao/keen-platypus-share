package kpreport

import kpbaseline "github.com/DataBoar/keen-platypus/go/kp-baseline"

// Options configures receipt rendering (#236).
type Options struct {
	// Classification optional baseline/suppression overlay from kp-baseline (#234).
	Classification *kpbaseline.Classification
	// DriverVersion is the SARIF tool.driver.version (default when empty).
	DriverVersion string
}
