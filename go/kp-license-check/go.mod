module github.com/DataBoar/keen-platypus/go/kp-license-check

go 1.27.0

require (
	github.com/DataBoar/keen-platypus/go/kpbuildstamp v0.0.0
	github.com/DataBoar/license-studio v0.0.0-00010101000000-000000000000
)

replace github.com/DataBoar/license-studio => ../../../license-studio-main

replace github.com/DataBoar/keen-platypus/go/kpbuildstamp => ../kpbuildstamp
