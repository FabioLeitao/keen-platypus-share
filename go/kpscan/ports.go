package kpscan

import (
	"bufio"
	"io"
	"sort"
	"strconv"
	"strings"
)

var DefaultWebPorts = []int{80, 443, 8080, 8443, 8000, 8008, 8088, 8089, 3000, 8888}

// ExtractOpenPorts reads kp-recon/nmap lines matching ^[0-9]+/tcp\s+open.
func ExtractOpenPorts(r io.Reader) []int {
	seen := map[int]struct{}{}
	sc := bufio.NewScanner(r)
	for sc.Scan() {
		line := sc.Text()
		if !OpenTCPPortRE.MatchString(line) {
			continue
		}
		num := strings.SplitN(line, "/", 2)[0]
		p, err := strconv.Atoi(num)
		if err != nil || p <= 0 || p > 65535 {
			continue
		}
		seen[p] = struct{}{}
	}
	out := make([]int, 0, len(seen))
	for p := range seen {
		out = append(out, p)
	}
	sort.Ints(out)
	return out
}

func UniqueSortedPorts(ports []int) []int {
	seen := map[int]struct{}{}
	for _, p := range ports {
		if p > 0 {
			seen[p] = struct{}{}
		}
	}
	out := make([]int, 0, len(seen))
	for p := range seen {
		out = append(out, p)
	}
	sort.Ints(out)
	return out
}

func JoinPorts(ports []int) string {
	parts := make([]string, 0, len(ports))
	for _, p := range ports {
		parts = append(parts, strconv.Itoa(p))
	}
	return strings.Join(parts, " ")
}
