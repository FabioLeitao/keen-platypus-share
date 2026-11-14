package main

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/http"
	"os"
	"os/exec"
	"strconv"
	"strings"
	"sync"
	"time"
)

const (
	ianaRDAPDNS  = "https://data.iana.org/rdap/dns.json"
	ianaRDAPIPv4 = "https://data.iana.org/rdap/ipv4.json"
	rdapUA       = "Keen-Platypus-kp-recon"
)

type bootSvc struct {
	keys []string
	urls []string
}

type rdapSummary struct {
	Query       string
	Kind        string
	Server      string
	Handle      string
	Name        string
	LDH         string
	CIDR        string
	Start       string
	End         string
	Org         string
	FN          string
	Status      []string
	Nameservers []string
	Events      []string
}

var (
	bootMu   sync.Mutex
	bootDNS  []bootSvc
	bootIPv4 []bootSvc
)

func rdapTimeoutSeconds() string {
	if v := os.Getenv("KP_RECON_RDAP_TIMEOUT"); v != "" {
		return v
	}
	return "15"
}

func skipPublicRDAP(target string) bool {
	if ip := net.ParseIP(target); ip != nil {
		return ip.IsLoopback() || ip.IsPrivate() || ip.IsUnspecified() ||
			ip.IsLinkLocalUnicast() || ip.IsLinkLocalMulticast() || ip.IsMulticast()
	}
	h := strings.ToLower(strings.TrimSuffix(target, "."))
	return h == "localhost" || strings.HasSuffix(h, ".localhost") || strings.HasSuffix(h, ".local")
}

func runRDAP(target, timeoutSec, redactBin string) error {
	if os.Getenv("KP_RECON_RDAP") == "0" {
		return nil
	}
	if skipPublicRDAP(target) {
		fmt.Fprintln(os.Stderr, "kp-recon: RDAP omitido (alvo loopback/privado — registro público não aplica)")
		return nil
	}
	sec, err := strconv.Atoi(timeoutSec)
	if err != nil || sec <= 0 {
		sec = 15
	}
	ctx, cancel := context.WithTimeout(context.Background(), time.Duration(sec)*time.Second)
	defer cancel()
	sum, err := lookupRDAP(ctx, target)
	if err != nil {
		fmt.Fprintf(os.Stderr, "[!] rdap: %v\n", err)
		return nil
	}
	return pipeRedact(redactBin, formatRDAP(sum))
}

func pipeRedact(redactBin, text string) error {
	cmd := exec.Command(redactBin)
	cmd.Stdin = strings.NewReader(text)
	cmd.Stdout = os.Stdout
	cmd.Stderr = os.Stderr
	if err := cmd.Run(); err != nil {
		fmt.Fprintf(os.Stderr, "[!] rdap: kp-redact: %v\n", err)
	}
	return nil
}

// isPrivateOrReserved reports whether ip is loopback, private, link-local,
// unique-local, unspecified or multicast — the addresses an SSRF via redirect
// would aim at. RDAP is a public-registry lookup; none of these are legitimate.
func isPrivateOrReserved(ip net.IP) bool {
	return ip.IsLoopback() || ip.IsPrivate() || ip.IsLinkLocalUnicast() ||
		ip.IsLinkLocalMulticast() || ip.IsUnspecified() || ip.IsMulticast()
}

// rdapCheckRedirect blocks SSRF via redirect: it caps the redirect chain and
// rejects any hop whose host is (or resolves to) a private/reserved address.
// RDAP servers come from the IANA bootstrap (authoritative, public); a redirect
// into the internal network is never legitimate here.
// assertPublicHost rejects a host that is (or resolves to) a private/reserved
// address. It guards BOTH the initial RDAP request and every redirect: the RDAP
// server URLs come from the IANA bootstrap JSON body (external data), so an entry
// pointing at 127.0.0.1 / link-local / a private range must never be fetched.
// (Residual DNS-rebinding TOCTOU is accepted: RDAP is a low-value target and the
// resolve-then-Do window is small; IP pinning would be disproportionate here.)
func assertPublicHost(host string) error {
	if host == "" {
		return fmt.Errorf("RDAP: host vazio")
	}
	if ip := net.ParseIP(host); ip != nil {
		if isPrivateOrReserved(ip) {
			return fmt.Errorf("RDAP: endereço não-público bloqueado (%s)", host)
		}
		return nil
	}
	ips, err := net.LookupIP(host)
	if err != nil {
		return fmt.Errorf("RDAP: não resolvi o host %q: %w", host, err)
	}
	for _, ip := range ips {
		if isPrivateOrReserved(ip) {
			return fmt.Errorf("RDAP: host resolve para endereço não-público, bloqueado (%s -> %s)", host, ip)
		}
	}
	return nil
}

// rdapCheckRedirect caps the redirect chain and rejects any hop whose host is
// (or resolves to) a private/reserved address.
func rdapCheckRedirect(req *http.Request, via []*http.Request) error {
	if len(via) >= 5 {
		return fmt.Errorf("RDAP: cadeia de redirects longa demais (%d)", len(via))
	}
	return assertPublicHost(req.URL.Hostname())
}

func lookupRDAP(ctx context.Context, target string) (rdapSummary, error) {
	client := &http.Client{
		Timeout:       0, // deadline comes from ctx
		CheckRedirect: rdapCheckRedirect,
	}
	if err := ensureBootstrap(ctx, client); err != nil {
		return rdapSummary{}, err
	}
	kind, path, urls := resolveRDAP(target)
	if kind == "" || len(urls) == 0 {
		return rdapSummary{}, fmt.Errorf("sem servidor RDAP no bootstrap IANA para %s (WHOIS-texto não ligado — este registro não está nos testes RIR/ccTLD/gTLD com RDAP)", target)
	}
	var last error
	for _, base := range urls {
		u := joinRDAP(base, path)
		sum, err := fetchRDAP(ctx, client, u)
		if err != nil {
			last = err
			continue
		}
		sum.Query = target
		sum.Kind = kind
		sum.Server = base
		return sum, nil
	}
	if last == nil {
		last = fmt.Errorf("nenhuma URL RDAP tentada")
	}
	return rdapSummary{}, last
}

func resolveRDAP(target string) (kind, path string, urls []string) {
	if ip := net.ParseIP(target); ip != nil && ip.To4() != nil {
		return "ip", "ip/" + ip.To4().String(), matchIPv4(ip)
	}
	host := strings.ToLower(strings.TrimSuffix(target, "."))
	return "domain", "domain/" + host, matchDNS(host)
}

func matchIPv4(ip net.IP) []string {
	bootMu.Lock()
	defer bootMu.Unlock()
	bestLen := -1
	var best []string
	for _, svc := range bootIPv4 {
		for _, cidr := range svc.keys {
			_, n, err := net.ParseCIDR(cidr)
			if err != nil || !n.Contains(ip) {
				continue
			}
			ones, _ := n.Mask.Size()
			if ones > bestLen {
				bestLen = ones
				best = svc.urls
			}
		}
	}
	return best
}

func matchDNS(host string) []string {
	bootMu.Lock()
	defer bootMu.Unlock()
	labels := strings.Split(host, ".")
	for i := 0; i < len(labels); i++ {
		suf := strings.Join(labels[i:], ".")
		for _, svc := range bootDNS {
			for _, k := range svc.keys {
				if strings.EqualFold(k, suf) {
					return svc.urls
				}
			}
		}
	}
	return nil
}

func joinRDAP(base, rel string) string {
	return strings.TrimRight(base, "/") + "/" + strings.TrimLeft(rel, "/")
}

func ensureBootstrap(ctx context.Context, client *http.Client) error {
	bootMu.Lock()
	ready := len(bootDNS) > 0 && len(bootIPv4) > 0
	bootMu.Unlock()
	if ready {
		return nil
	}
	dns, err := fetchBootstrap(ctx, client, ianaRDAPDNS)
	if err != nil {
		return fmt.Errorf("bootstrap DNS IANA: %w", err)
	}
	ipv4, err := fetchBootstrap(ctx, client, ianaRDAPIPv4)
	if err != nil {
		return fmt.Errorf("bootstrap IPv4 IANA: %w", err)
	}
	bootMu.Lock()
	if len(bootDNS) == 0 {
		bootDNS = dns
	}
	if len(bootIPv4) == 0 {
		bootIPv4 = ipv4
	}
	bootMu.Unlock()
	return nil
}

func fetchBootstrap(ctx context.Context, client *http.Client, url string) ([]bootSvc, error) {
	body, err := httpGet(ctx, client, url)
	if err != nil {
		return nil, err
	}
	var file struct {
		Services [][]json.RawMessage `json:"services"`
	}
	if err := json.Unmarshal(body, &file); err != nil {
		return nil, err
	}
	out := make([]bootSvc, 0, len(file.Services))
	for _, row := range file.Services {
		if len(row) < 2 {
			continue
		}
		var keys, urls []string
		if err := json.Unmarshal(row[0], &keys); err != nil {
			continue
		}
		if err := json.Unmarshal(row[1], &urls); err != nil {
			continue
		}
		out = append(out, bootSvc{keys: keys, urls: urls})
	}
	if len(out) == 0 {
		return nil, fmt.Errorf("bootstrap vazio: %s", url)
	}
	return out, nil
}

func fetchRDAP(ctx context.Context, client *http.Client, url string) (rdapSummary, error) {
	body, err := httpGet(ctx, client, url)
	if err != nil {
		return rdapSummary{}, err
	}
	return parseRDAPJSON(body)
}

func httpGet(ctx context.Context, client *http.Client, url string) ([]byte, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, url, nil) //#nosec G704 -- url host validated by assertPublicHost (initial request AND redirects) against private/reserved (SSRF guard); server list from IANA bootstrap
	if err != nil {
		return nil, err
	}
	req.Header.Set("User-Agent", rdapUA)
	req.Header.Set("Accept", "application/rdap+json, application/json")
	if err := assertPublicHost(req.URL.Hostname()); err != nil {
		return nil, err
	}
	resp, err := client.Do(req) //#nosec G704 -- url host validated by assertPublicHost (initial request AND redirects) against private/reserved (SSRF guard); server list from IANA bootstrap
	if err != nil {
		return nil, err
	}
	defer func() { _ = resp.Body.Close() }()
	body, err := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
	if err != nil {
		return nil, err
	}
	if resp.StatusCode != http.StatusOK {
		return nil, fmt.Errorf("HTTP %d from %s", resp.StatusCode, url)
	}
	return body, nil
}

func parseRDAPJSON(body []byte) (rdapSummary, error) {
	var raw struct {
		Handle          string            `json:"handle"`
		Name            string            `json:"name"`
		LdhName         string            `json:"ldhName"`
		StartAddress    string            `json:"startAddress"`
		EndAddress      string            `json:"endAddress"`
		Status          []string          `json:"status"`
		ObjectClassName string            `json:"objectClassName"`
		Nameservers     []json.RawMessage `json:"nameservers"`
		Cidr0Cidrs      []struct {
			V4prefix string `json:"v4prefix"`
			Length   int    `json:"length"`
		} `json:"cidr0_cidrs"`
		Entities []json.RawMessage `json:"entities"`
		Events   []struct {
			EventAction string `json:"eventAction"`
			EventDate   string `json:"eventDate"`
		} `json:"events"`
	}
	if err := json.Unmarshal(body, &raw); err != nil {
		return rdapSummary{}, fmt.Errorf("RDAP JSON: %w", err)
	}
	sum := rdapSummary{
		Handle: raw.Handle,
		Name:   raw.Name,
		LDH:    raw.LdhName,
		Start:  raw.StartAddress,
		End:    raw.EndAddress,
		Status: raw.Status,
	}
	if len(raw.Cidr0Cidrs) > 0 && raw.Cidr0Cidrs[0].V4prefix != "" {
		sum.CIDR = fmt.Sprintf("%s/%d", raw.Cidr0Cidrs[0].V4prefix, raw.Cidr0Cidrs[0].Length)
	}
	for _, ns := range raw.Nameservers {
		var n struct {
			LdhName string `json:"ldhName"`
		}
		if json.Unmarshal(ns, &n) == nil && n.LdhName != "" {
			sum.Nameservers = append(sum.Nameservers, n.LdhName)
		}
	}
	sum.Org, sum.FN = collectVCard(raw.Entities)
	for _, ev := range raw.Events {
		if ev.EventAction == "" {
			continue
		}
		sum.Events = append(sum.Events, ev.EventAction+"="+ev.EventDate)
	}
	if sum.Handle == "" && sum.LDH == "" && sum.Name == "" && sum.Org == "" {
		return rdapSummary{}, fmt.Errorf("RDAP JSON sem handle/domínio/org")
	}
	return sum, nil
}

func collectVCard(entities []json.RawMessage) (org, fn string) {
	for _, raw := range entities {
		var e map[string]json.RawMessage
		if json.Unmarshal(raw, &e) != nil {
			continue
		}
		if v, ok := e["vcardArray"]; ok {
			o, f := parseVCardArray(v)
			if org == "" {
				org = o
			}
			if fn == "" {
				fn = f
			}
		}
		if nested, ok := e["entities"]; ok {
			var kids []json.RawMessage
			if json.Unmarshal(nested, &kids) == nil {
				o, f := collectVCard(kids)
				if org == "" {
					org = o
				}
				if fn == "" {
					fn = f
				}
			}
		}
	}
	return org, fn
}

func parseVCardArray(raw json.RawMessage) (org, fn string) {
	var arr []json.RawMessage
	if json.Unmarshal(raw, &arr) != nil || len(arr) < 2 {
		return "", ""
	}
	var props [][]json.RawMessage
	if json.Unmarshal(arr[1], &props) != nil {
		return "", ""
	}
	for _, p := range props {
		if len(p) < 4 {
			continue
		}
		var name string
		if json.Unmarshal(p[0], &name) != nil {
			continue
		}
		var val string
		if json.Unmarshal(p[len(p)-1], &val) != nil || val == "" {
			continue
		}
		switch name {
		case "org":
			if org == "" {
				org = val
			}
		case "fn":
			if fn == "" {
				fn = val
			}
		}
	}
	return org, fn
}

func formatRDAP(s rdapSummary) string {
	var b strings.Builder
	b.WriteString("=== kp-recon RDAP ===\n")
	fmt.Fprintf(&b, "query: %s (%s)\n", s.Query, s.Kind)
	if s.Server != "" {
		fmt.Fprintf(&b, "rdap_server: %s\n", s.Server)
	}
	if s.LDH != "" {
		fmt.Fprintf(&b, "ldhName: %s\n", s.LDH)
	}
	if s.Handle != "" {
		fmt.Fprintf(&b, "handle: %s\n", s.Handle)
	}
	if s.Name != "" {
		fmt.Fprintf(&b, "name: %s\n", s.Name)
	}
	if s.CIDR != "" {
		fmt.Fprintf(&b, "cidr: %s\n", s.CIDR)
	}
	if s.Start != "" || s.End != "" {
		fmt.Fprintf(&b, "range: %s - %s\n", s.Start, s.End)
	}
	org := s.Org
	if org == "" {
		org = s.FN
	}
	if org != "" {
		fmt.Fprintf(&b, "org: %s\n", org)
	}
	if len(s.Status) > 0 {
		fmt.Fprintf(&b, "status: %s\n", strings.Join(s.Status, ", "))
	}
	if len(s.Nameservers) > 0 {
		fmt.Fprintf(&b, "nameservers: %s\n", strings.Join(s.Nameservers, ", "))
	}
	if len(s.Events) > 0 {
		fmt.Fprintf(&b, "events: %s\n", strings.Join(s.Events, "; "))
	}
	b.WriteByte('\n')
	return b.String()
}
