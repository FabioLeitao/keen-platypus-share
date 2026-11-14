module github.com/DataBoar/keen-platypus/go/kp-receipt-validate

go 1.24.0

require (
	github.com/DataBoar/keen-platypus/go/kpbuildstamp v0.0.0
	github.com/DataBoar/keen-platypus/go/kpreceipt v0.0.0
)

replace github.com/DataBoar/keen-platypus/go/kpreceipt => ../kpreceipt

replace github.com/DataBoar/keen-platypus/go/kpbuildstamp => ../kpbuildstamp
