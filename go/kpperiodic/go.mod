module github.com/DataBoar/keen-platypus/go/kpperiodic

go 1.24.0

require (
	github.com/DataBoar/keen-platypus/go/kpfilesafe v0.0.0
	github.com/DataBoar/keen-platypus/go/kpreceipt v0.0.0
)

replace github.com/DataBoar/keen-platypus/go/kpfilesafe => ../kpfilesafe

replace github.com/DataBoar/keen-platypus/go/kpreceipt => ../kpreceipt
