module github.com/DataBoar/keen-platypus/go/kp-template-scan

go 1.24.0

require github.com/DataBoar/keen-platypus/go/kpscan v0.0.0

require (
	github.com/DataBoar/keen-platypus/go/kpbuildstamp v0.0.0
	gopkg.in/yaml.v3 v3.0.1
)

replace github.com/DataBoar/keen-platypus/go/kpscan => ../kpscan

replace github.com/DataBoar/keen-platypus/go/kpbuildstamp => ../kpbuildstamp
