module github.com/DataBoar/keen-platypus/go/kpinject

go 1.24.0

require (
	github.com/DataBoar/keen-platypus/go/kpcandidate v0.0.0
	github.com/DataBoar/keen-platypus/go/kpreceipt v0.0.0
)

require (
	github.com/DataBoar/keen-platypus/go/kpbudget v0.0.0 // indirect
	github.com/DataBoar/keen-platypus/go/kpgit v0.0.0 // indirect
)

replace github.com/DataBoar/keen-platypus/go/kpcandidate => ../kpcandidate

replace github.com/DataBoar/keen-platypus/go/kpgit => ../kpgit

replace github.com/DataBoar/keen-platypus/go/kpreceipt => ../kpreceipt

replace github.com/DataBoar/keen-platypus/go/kpbudget => ../kpbudget
