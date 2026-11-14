package main

import (
	"fmt"
	"os"
	"os/exec"
	"strconv"
)

func nmapTimeoutSeconds() string {
	if v := os.Getenv("KP_ZERO_RECON_NMAP_TIMEOUT"); v != "" {
		fmt.Fprintln(os.Stderr, "kp-recon: aviso — KP_ZERO_RECON_NMAP_TIMEOUT está deprecated, use KP_RECON_NMAP_TIMEOUT")
	}
	if v := os.Getenv("KP_RECON_NMAP_TIMEOUT"); v != "" {
		return v
	}
	if v := os.Getenv("KP_ZERO_RECON_NMAP_TIMEOUT"); v != "" {
		return v
	}
	return "60"
}

func runNmap(target, timeoutSec, redactBin string) error {
	if _, err := exec.LookPath("nmap"); err != nil {
		fmt.Fprintln(os.Stderr, "[!] nmap não instalado — não dá pra rodar o estágio 1")
		return err
	}
	if _, err := strconv.Atoi(timeoutSec); err != nil {
		timeoutSec = "60"
	}
	timeoutBin, err := exec.LookPath("timeout")
	if err != nil {
		fmt.Fprintln(os.Stderr, "[!] timeout não instalado — não dá pra limitar o nmap")
		return err
	}
	nmap, err := exec.LookPath("nmap")
	if err != nil {
		fmt.Fprintln(os.Stderr, "[!] nmap não instalado — não dá pra rodar o estágio 1")
		return err
	}
	cmd := exec.Command(timeoutBin, timeoutSec+"s", nmap, "-sV", "--open", "--script", "default and safe", target) //#nosec G702,G204 -- target validated by ValidateSingleTarget (first char alnum, no metachars/CIDR) before this; exec.Command, no shell
	redact := exec.Command(redactBin)
	stdout, err := cmd.StdoutPipe()
	if err != nil {
		return err
	}
	cmd.Stderr = cmd.Stdout
	redact.Stdin = stdout
	redact.Stdout = os.Stdout
	redact.Stderr = os.Stderr
	if err := cmd.Start(); err != nil {
		return err
	}
	if err := redact.Start(); err != nil {
		_ = cmd.Process.Kill()
		return err
	}
	nmapErr := cmd.Wait()
	redactErr := redact.Wait()
	if nmapErr != nil || redactErr != nil {
		fmt.Fprintf(os.Stdout, "[!] nmap: timeout (%ss) ou erro\n", timeoutSec)
	}
	return nil
}
