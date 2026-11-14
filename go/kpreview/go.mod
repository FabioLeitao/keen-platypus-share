module github.com/DataBoar/keen-platypus/go/kpreview

go 1.24.0

require (
	github.com/DataBoar/keen-platypus/go/kpconfigguard v0.0.0
	github.com/DataBoar/keen-platypus/go/kpgit v0.0.0
	github.com/DataBoar/keen-platypus/go/kpreceipt v0.0.0
)

replace github.com/DataBoar/keen-platypus/go/kpconfigguard => ../kpconfigguard

replace github.com/DataBoar/keen-platypus/go/kpgit => ../kpgit

replace github.com/DataBoar/keen-platypus/go/kpreceipt => ../kpreceipt

replace github.com/DataBoar/keen-platypus/go/kpbuildstamp => ../kpbuildstamp
