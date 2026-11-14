// kp-acp is the persistent ACP session helper of the KP orchestrators (kp-review-phased).
//
// The orchestrator keeps ONE kp-acp process for the whole run and asks it questions over
// stdio, one JSON object per line; every request gets exactly one JSON line back. kp-acp
// keeps one agent process per provider profile (the harness `zero acp`), so the agent and
// its warm prefix stay loaded between questions instead of being closed after each one.
//
// Requests (fields not listed are ignored):
//
//	{"id":1,"op":"hello"}
//	{"id":2,"op":"session","profile":"p","cwd":"/repo","model":"m","mode":"plan"}
//	{"id":3,"op":"prompt","profile":"p","session":"<id>","text_file":"/tmp/q.txt","model":"m","timeout_s":600}
//	{"id":4,"op":"quit"}
//
// The agent command comes from KP_HARNESS_ACP_CMD (full argv), else
// "<KP_ZERO_ACP_BIN | KP_HARNESS_CMD | zero> <KP_HARNESS_ACP_SUBCOMMAND | acp>". The provider
// profile is passed to the agent through the environment variable named by
// KP_HARNESS_PROVIDER_ENV (default ZERO_PROVIDER).
package main

import (
	"bufio"
	"encoding/json"
	"fmt"
	"github.com/DataBoar/keen-platypus/go/kpbuildstamp"
	"os"
)

func main() {
	kpbuildstamp.ExitIfRequested(os.Args[1:])
	if len(os.Args) > 1 && (os.Args[1] == "-h" || os.Args[1] == "--help") {
		fmt.Println("kp-acp: persistent ACP session helper (JSON lines on stdin/stdout); see package docs")
		return
	}
	srv := newServer(agentArgv(), os.Stderr)
	defer srv.closeAll()
	in := bufio.NewScanner(os.Stdin)
	in.Buffer(make([]byte, 0, 1<<20), 64<<20)
	out := json.NewEncoder(os.Stdout)
	for in.Scan() {
		line := in.Bytes()
		if len(line) == 0 {
			continue
		}
		resp, quit := srv.handleLine(line)
		if err := out.Encode(resp); err != nil {
			fmt.Fprintln(os.Stderr, "kp-acp: write:", err)
			return
		}
		if quit {
			return
		}
	}
}
