package main

import (
	"fmt"
	"io"
	"os"
	"os/exec"
	"runtime"
	"strconv"
	"strings"
	"syscall"
	"time"

	"github.com/DataBoar/keen-platypus/go/kpscan"
)

func tsharkExfilDurationSec() int {
	return kpscan.EnvInt([]string{"KP_TEMPLATE_SCAN_TSHARK_DURATION_SEC"}, 20)
}

func tsharkExfilIfaces() []string {
	if v := os.Getenv("KP_TEMPLATE_SCAN_TSHARK_IFACE"); v != "" {
		return []string{v}
	}
	// DNS for template-update / GitHub is not loopback-only; try any, then lo.
	if runtime.GOOS != "linux" {
		if iface := kpscan.CaptureIface("default"); iface != "" {
			return []string{iface}
		}
	}
	return []string{"any", "lo"}
}

func startExfilCapture() (cap *exec.Cmd, pcapPath string, ok bool) {
	if !kpscan.Truthy(os.Getenv("KP_TEMPLATE_SCAN_TSHARK_EXFIL")) || kpscan.Which("tshark") == "" {
		return nil, "", false
	}
	pcap, err := os.CreateTemp("", "kp-tpl-exfil-*.pcap")
	if err != nil {
		return nil, "", false
	}
	pcapPath = pcap.Name()
	_ = pcap.Close()
	dur := strconv.Itoa(tsharkExfilDurationSec())
	for _, iface := range tsharkExfilIfaces() {
		cmd := exec.Command("tshark", "-i", iface, "-f", "udp port 53 or tcp port 53", //#nosec G204 -- tshark with a fixed BPF filter + KP-selected iface (tsharkExfilIfaces); KP temp pcap path; exec.Command, no shell
			"-w", pcapPath, "-a", "duration:"+dur, "-q")
		cmd.Stdout = io.Discard
		cmd.Stderr = io.Discard
		if err := cmd.Start(); err != nil {
			continue
		}
		time.Sleep(200 * time.Millisecond)
		active := exfilCaptureStillActive(cmd, pcapPath)
		// Without /proc the proof is a non-empty pcap; tshark took 300 to 500 ms to write it on FreeBSD.
		for i := 0; !active && runtime.GOOS != "linux" && i < 20; i++ {
			time.Sleep(100 * time.Millisecond)
			active = exfilCaptureStillActive(cmd, pcapPath)
		}
		if !active {
			// os.Stderr matches scan.go, which also writes this path on the process stderr.
			fmt.Fprintln(os.Stderr, "kp-template-scan: [tshark exfil] captura NAO ativa: sem evidencia (nao e ausencia de exfiltracao)")
			return cmd, pcapPath, false
		}
		return cmd, pcapPath, true
	}
	_ = os.Remove(pcapPath)
	return nil, "", false
}

// stopExfilCapture ends the capture that startExfilCapture began, reports the
// DNS queries when the capture was active, and always removes the pcap: an
// inactive capture still created its kp-tpl-exfil-*.pcap (#461).
func stopExfilCapture(cap *exec.Cmd, pcapPath string, active bool, stderr io.Writer) {
	if cap != nil && cap.Process != nil {
		_ = cap.Process.Signal(os.Interrupt)
		_ = cap.Wait()
	}
	if pcapPath == "" {
		return
	}
	if active {
		reportDNSExfil(pcapPath, stderr)
	}
	_ = os.Remove(pcapPath)
}

// exfilCaptureStillActive is true only when the capture process has not exited
// and the pcap file exists. A zombie still answers Signal(0), so Linux reads
// the state in /proc/<pid>/stat (the field after the comm ')') and treats Z
// and X as dead. Without /proc, Signal(0) plus a non-empty pcap is the check.
func exfilCaptureStillActive(cmd *exec.Cmd, pcapPath string) bool {
	if cmd == nil || cmd.Process == nil {
		return false
	}
	if state, ok := procStatState(cmd.Process.Pid); ok {
		if state == "Z" || state == "X" {
			return false
		}
		st, err := os.Stat(pcapPath)
		return err == nil && st.Mode().IsRegular()
	}
	if err := cmd.Process.Signal(syscall.Signal(0)); err != nil {
		return false
	}
	st, err := os.Stat(pcapPath)
	return err == nil && st.Mode().IsRegular() && st.Size() > 0
}

func procStatState(pid int) (string, bool) {
	b, err := os.ReadFile("/proc/" + strconv.Itoa(pid) + "/stat")
	if err != nil {
		return "", false
	}
	s := string(b)
	i := strings.LastIndex(s, ")")
	if i < 0 || i+2 >= len(s) {
		return "", false
	}
	fields := strings.Fields(s[i+1:])
	if len(fields) == 0 {
		return "", false
	}
	return fields[0], true
}
