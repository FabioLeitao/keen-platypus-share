package kpreview

import (
	"os/exec"

	"github.com/DataBoar/keen-platypus/go/kpgit"
)

func commandOutside(root, name string, args ...string) (*exec.Cmd, error) {
	bin, err := kpgit.TrustedTool(root, name)
	if err != nil {
		return nil, err
	}
	return exec.Command(bin, args...), nil //#nosec G204 -- path is TrustedTool, outside the target; args are fixed subcommands
}
