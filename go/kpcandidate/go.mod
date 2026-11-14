module github.com/DataBoar/keen-platypus/go/kpcandidate

go 1.24.0

require (
	github.com/DataBoar/keen-platypus/go/kpbudget v0.0.0
	github.com/DataBoar/keen-platypus/go/kpgit v0.0.0
	github.com/DataBoar/keen-platypus/go/kpreceipt v0.0.0
)

replace github.com/DataBoar/keen-platypus/go/kpbudget => ../kpbudget

replace github.com/DataBoar/keen-platypus/go/kpgit => ../kpgit

replace github.com/DataBoar/keen-platypus/go/kpreceipt => ../kpreceipt
