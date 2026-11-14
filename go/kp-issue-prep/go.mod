module github.com/DataBoar/keen-platypus/go/kp-issue-prep

go 1.24.0

require github.com/DataBoar/keen-platypus/go/kpreview v0.0.0

require (
	github.com/DataBoar/keen-platypus/go/kpbuildstamp v0.0.0
	github.com/DataBoar/keen-platypus/go/kpconfigguard v0.0.0 // indirect
	github.com/DataBoar/keen-platypus/go/kpgit v0.0.0 // indirect
	github.com/DataBoar/keen-platypus/go/kpreceipt v0.0.0 // indirect
)

replace github.com/DataBoar/keen-platypus/go/kpreview => ../kpreview

replace github.com/DataBoar/keen-platypus/go/kpgit => ../kpgit

replace github.com/DataBoar/keen-platypus/go/kpconfigguard => ../kpconfigguard

replace github.com/DataBoar/keen-platypus/go/kpreceipt => ../kpreceipt

replace github.com/DataBoar/keen-platypus/go/kpscan => ../kpscan

replace github.com/DataBoar/keen-platypus/go/kpbuildstamp => ../kpbuildstamp
