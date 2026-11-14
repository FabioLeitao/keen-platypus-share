module github.com/DataBoar/keen-platypus/go/kp-stage4

go 1.24.0

require (
	github.com/DataBoar/keen-platypus/go/kpbuildstamp v0.0.0
	github.com/DataBoar/keen-platypus/go/kpfinding v0.0.0
)

replace github.com/DataBoar/keen-platypus/go/kpfinding => ../kpfinding

replace github.com/DataBoar/keen-platypus/go/kpbuildstamp => ../kpbuildstamp
