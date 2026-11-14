package kpscan

import (
	"os"
	"strconv"
	"strings"
)

func ConfirmHTTPURL(target string, port, curlTimeout int, httpsOnly bool) string {
	if Which("curl") == "" {
		return ""
	}
	schemes := []string{"http", "https"}
	if httpsOnly {
		schemes = []string{"https"}
	}
	for _, scheme := range schemes {
		url := scheme + "://" + target + ":" + strconv.Itoa(port)
		argv := []string{"curl", "-sS", "-k", "-o", "/dev/null", "-w", "", "--max-time", strconv.Itoa(curlTimeout), "-I", url}
		_, status := RunArgv(argv, curlTimeout, nil)
		if status == 0 {
			return url
		}
	}
	return ""
}

func ConfirmHTTPS(target string, port, curlTimeout int) bool {
	return ConfirmHTTPURL(target, port, curlTimeout, true) != ""
}

type ConfirmedPort struct {
	Port int
	URL  string
}

func ConfirmWebPorts(target string, ports []int, curlTimeout int) []ConfirmedPort {
	var out []ConfirmedPort
	for _, port := range ports {
		url := ConfirmHTTPURL(target, port, curlTimeout, false)
		if url == "" {
			continue
		}
		out = append(out, ConfirmedPort{Port: port, URL: url})
	}
	return out
}

func StdinIsPipe() bool {
	st, err := os.Stdin.Stat()
	if err != nil {
		return false
	}
	return st.Mode()&os.ModeCharDevice == 0
}

func EnvInt(keys []string, def int) int {
	for _, k := range keys {
		if v := os.Getenv(k); v != "" {
			n, err := strconv.Atoi(v)
			if err == nil && n > 0 {
				return n
			}
		}
	}
	return def
}

func EnvDeprecatedWarn(old, neu string, stderr *strings.Builder) {
	if os.Getenv(old) != "" {
		stderr.WriteString("aviso — " + old + " está deprecated, use " + neu + "\n")
	}
}
