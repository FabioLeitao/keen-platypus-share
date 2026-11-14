module github.com/DataBoar/keen-platypus/go/kp-striker

go 1.24.0

require (
	github.com/DataBoar/keen-platypus/go/kpfinding v0.0.0
	github.com/DataBoar/keen-platypus/go/kpscan v0.0.0
)

replace github.com/DataBoar/keen-platypus/go/kpscan => ../kpscan

replace github.com/DataBoar/keen-platypus/go/kpfinding => ../kpfinding
