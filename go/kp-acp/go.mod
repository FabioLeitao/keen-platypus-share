module github.com/DataBoar/keen-platypus/go/kp-acp

go 1.24.0

require (
	github.com/DataBoar/keen-platypus/go/kpacp v0.0.0
	github.com/DataBoar/keen-platypus/go/kpbuildstamp v0.0.0
	github.com/coder/acp-go-sdk v0.13.5
)

replace github.com/DataBoar/keen-platypus/go/kpacp => ../kpacp

replace github.com/DataBoar/keen-platypus/go/kpbuildstamp => ../kpbuildstamp
