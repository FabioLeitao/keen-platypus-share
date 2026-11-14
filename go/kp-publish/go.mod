module github.com/DataBoar/keen-platypus/go/kp-publish

go 1.24.0

require (
	github.com/DataBoar/keen-platypus/go/kpbuildstamp v0.0.0
	github.com/DataBoar/keen-platypus/go/kpgit v0.0.0
)

require github.com/DataBoar/keen-platypus/go/kpreceipt v0.0.0 // indirect

replace github.com/DataBoar/keen-platypus/go/kpbuildstamp => ../kpbuildstamp

replace github.com/DataBoar/keen-platypus/go/kpgit => ../kpgit

replace github.com/DataBoar/keen-platypus/go/kpreceipt => ../kpreceipt
