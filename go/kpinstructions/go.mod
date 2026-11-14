module github.com/DataBoar/keen-platypus/go/kpinstructions

go 1.24.0

require github.com/DataBoar/keen-platypus/go/kppolicy v0.0.0

require (
	github.com/DataBoar/keen-platypus/go/kp-baseline v0.0.0 // indirect
	github.com/DataBoar/keen-platypus/go/kpgit v0.0.0 // indirect
	github.com/DataBoar/keen-platypus/go/kpreceipt v0.0.0 // indirect
)

replace github.com/DataBoar/keen-platypus/go/kppolicy => ../kppolicy

replace github.com/DataBoar/keen-platypus/go/kp-baseline => ../kp-baseline

replace github.com/DataBoar/keen-platypus/go/kpgit => ../kpgit

replace github.com/DataBoar/keen-platypus/go/kpreceipt => ../kpreceipt

replace github.com/DataBoar/keen-platypus/go/kpbuildstamp => ../kpbuildstamp
