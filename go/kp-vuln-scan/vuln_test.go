package main

import "testing"

func TestParseHelp(t *testing.T) {
	opt := parseVulnArgs([]string{"-h"})
	if !opt.help {
		t.Fatal("help")
	}
}

func TestParseTsharkFlag(t *testing.T) {
	opt := parseVulnArgs([]string{"127.0.0.1", "--tshark-tls-verify", "--nmap-output", "x.txt"})
	if opt.target != "127.0.0.1" || !opt.tsharkTLSVerify || opt.nmapOutput != "x.txt" {
		t.Fatalf("%+v", opt)
	}
}
