package main

import "testing"

// A help request is not a target: it must not end in "REJEITADO" with exit 1.
func TestHelpExitsZeroWithoutScanning(t *testing.T) {
	for _, flag := range []string{"--help", "-h"} {
		if code := run([]string{"kp-recon", flag}); code != 0 {
			t.Errorf("run(%s) = %d, want 0", flag, code)
		}
	}
	if code := run([]string{"kp-recon"}); code != 1 {
		t.Errorf("run() without a target = %d, want 1", code)
	}
}
