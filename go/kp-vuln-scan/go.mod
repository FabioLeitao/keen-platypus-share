module github.com/DataBoar/keen-platypus/go/kp-vuln-scan

go 1.24.0

require (
	github.com/DataBoar/keen-platypus/go/kpbuildstamp v0.0.0
	github.com/DataBoar/keen-platypus/go/kpscan v0.0.0
)

replace github.com/DataBoar/keen-platypus/go/kpscan => ../kpscan

replace github.com/DataBoar/keen-platypus/go/kpbuildstamp => ../kpbuildstamp
