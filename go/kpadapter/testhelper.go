package kpadapter

import (
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"time"
)

const (
	execTestHelperEnv  = "KP_ADAPTER_EXEC_TEST_HELPER"
	execTestWantHelper = "KP_ADAPTER_EXEC_WANT_HELPER"
)

// helperCommand returns a command that re-execs the current test binary as a helper subprocess.
func helperCommand(t helperTest, mode string) *exec.Cmd {
	cmd := exec.Command(os.Args[0], "-test.run=^"+t.Name()+"$") //#nosec G204,G702 -- test helper re-execs the test binary (os.Args[0]); test-only
	cmd.Env = append(os.Environ(), execTestWantHelper+"=1", execTestHelperEnv+"="+mode)
	return cmd
}

type helperTest interface {
	Name() string
}

func maybeRunExecTestHelper(t helperTest) bool {
	if os.Getenv(execTestWantHelper) != "1" {
		return false
	}
	dispatchExecTestHelper(os.Getenv(execTestHelperEnv))
	return true
}

func dispatchExecTestHelper(mode string) {
	switch mode {
	case "sleep30":
		time.Sleep(30 * time.Second)
	case "print_then_sleep":
		fmt.Print("x")
		time.Sleep(30 * time.Second)
	case "grandchild_hold":
		fmt.Print("x")
		sub := exec.Command("sh", "-c", "sleep 30")
		sub.Stdout = os.Stdout
		if err := sub.Start(); err != nil {
			os.Exit(2)
		}
		time.Sleep(30 * time.Second)
	case "flood_stdout":
		buf := make([]byte, 64*1024)
		for i := range buf {
			buf[i] = 'a'
		}
		for {
			if _, err := os.Stdout.Write(buf); err != nil {
				os.Exit(0)
			}
		}
	case "flood_stderr":
		buf := make([]byte, 64*1024)
		for i := range buf {
			buf[i] = 'b'
		}
		for {
			if _, err := os.Stderr.Write(buf); err != nil {
				os.Exit(0)
			}
		}
	case "flood_both":
		bufOut := make([]byte, 32*1024)
		bufErr := make([]byte, 32*1024)
		for i := range bufOut {
			bufOut[i] = 'a'
		}
		for i := range bufErr {
			bufErr[i] = 'b'
		}
		go func() {
			for {
				_, _ = os.Stdout.Write(bufOut)
			}
		}()
		go func() {
			for {
				_, _ = os.Stderr.Write(bufErr)
			}
		}()
		select {}
	case "path_lookup":
		runPathLookupHelper()
	case "env_probe":
		runEnvProbeHelper()
	case "version_banner":
		fmt.Print("\x1b[31m1.2.3\u2603\x1b[0m\n")
	case "semgrep_env":
		runSemgrepEnvHelper()
	default:
		fmt.Fprintf(os.Stderr, "unknown helper mode %q\n", mode)
		os.Exit(2)
	}
	os.Exit(0)
}

func runSemgrepEnvHelper() {
	want := map[string]string{
		"SEMGREP_SEND_METRICS":  "off",
		"SEMGREP_VERSION_CHECK": "0",
	}
	for name, wantVal := range want {
		got, ok := os.LookupEnv(name)
		if !ok || got != wantVal {
			fmt.Fprintf(os.Stderr, "semgrep_env:%s\n", name)
			os.Exit(6)
		}
	}
	if v, ok := os.LookupEnv("SEMGREP_APP_TOKEN"); ok && v != "" {
		fmt.Fprintf(os.Stderr, "semgrep_env:token_present\n")
		os.Exit(7)
	}
	os.Exit(0)
}

func testHelperExtraEnv(mode string) []string {
	return []string{
		execTestWantHelper + "=1",
		execTestHelperEnv + "=" + mode,
	}
}

func runPathLookupHelper() {
	const probeName = "kp_adapter_path_probe_bin"
	path, err := exec.LookPath(probeName)
	if err != nil {
		fmt.Fprintf(os.Stderr, "lookup_fail:%v\n", err)
		os.Exit(8)
	}
	if strings.Contains(path, string(filepath.Separator)+"rel"+string(filepath.Separator)) {
		fmt.Fprintf(os.Stderr, "lookup_ok:%s\n", path)
		os.Exit(9)
	}
	fmt.Fprintf(os.Stderr, "lookup_ok:%s\n", path)
	os.Exit(0)
}

func runEnvProbeHelper() {
	forbidden := []string{
		"GH_TOKEN", "BW_SESSION", "SSH_AUTH_SOCK", "AWS_SECRET_ACCESS_KEY",
		"SEMGREP_APP_TOKEN", "HTTPS_PROXY", "KP_FAKE_SECRET_TOKEN",
		"GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE",
	}
	for _, name := range forbidden {
		if _, ok := os.LookupEnv(name); ok {
			fmt.Fprintf(os.Stderr, "forbidden:%s\n", name)
			os.Exit(3)
		}
	}
	mustHave := []string{"PATH", "HOME"}
	for _, name := range mustHave {
		if _, ok := os.LookupEnv(name); !ok {
			fmt.Fprintf(os.Stderr, "missing:%s\n", name)
			os.Exit(4)
		}
	}
	for _, want := range []struct{ name, val string }{
		{"GIT_CONFIG_GLOBAL", "/dev/null"},
		{"GIT_CONFIG_NOSYSTEM", "1"},
		{"LC_ALL", "C"},
	} {
		got, ok := os.LookupEnv(want.name)
		if !ok || got != want.val {
			fmt.Fprintf(os.Stderr, "want_env:%s=%s got %q ok=%v\n", want.name, want.val, got, ok)
			os.Exit(5)
		}
	}
	os.Exit(0)
}
