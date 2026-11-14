package main

import (
	"bytes"
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"time"
)

const (
	exitOK          = 0
	exitRejected    = 1
	exitUsage       = 2
	exitMissingTool = 3
	exitRateLimited = 4
	usageText       = `uso: kp-cred-check --target <alvo-único> --path </caminho/login> \
  --user <valor-único> --password <valor-único> [opções]

Testa exatamente UM par user/password anunciado — nunca wordlist/varredura.
Requer confirmação explícita: --confirmo-teste-unico ou KP_CRED_CHECK_CONFIRM=1.

Opções:
  --confirmo-teste-unico   confirmação do executor (camada 2)
  --user-field <nome>      campo POST do usuário (default: username)
  --password-field <nome>  campo POST da senha (default: password)
  --allow-http             usa http:// (lab); default exige https://
  -h, --help               esta ajuda

Env: KP_CRED_CHECK_TIMEOUT (default 30), KP_ZERO_CRED_CHECK_TIMEOUT (deprecated),
     KP_CRED_CHECK_CONFIRM=1, KP_CRED_CHECK_AUDIT_FILE (append redigido)
`
)

var (
	multiTargetRE  = regexp.MustCompile(`[,\*/[:space:]]`)
	dottedQuadRE   = regexp.MustCompile(`^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$`)
	numericRangeRE = regexp.MustCompile(`^[0-9.-]+$`)
	hostnameRE     = regexp.MustCompile(
		`^[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?(\.[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?)*$`,
	)
	rateLimitRE    = regexp.MustCompile(`(?i)too many attempts|locked|bloqueado|account lock|rate limit|temporarily blocked`)
	loginFailedRE  = regexp.MustCompile(`(?i)invalid|incorrect|failed|denied|unauthorized|bad credentials|login failed`)
	httpStatusLine = regexp.MustCompile(`(?i)^HTTP/`)
)

type options struct {
	help          bool
	usage         string
	target        string
	loginPath     string
	user          string
	password      string
	userField     string
	passwordField string
	allowHTTP     bool
	confirmCLI    bool
	targetSeen    bool
	pathSeen      bool
	userSeen      bool
	passwordSeen  bool
	userFieldSeen bool
	passFieldSeen bool
	dupReject     string
}

func parseArgs(args []string) options {
	opt := options{userField: "username", passwordField: "password"}
	need := func(flag string, i int) bool {
		if i+1 >= len(args) {
			opt.usage = fmt.Sprintf("kp-cred-check: %s exige um valor", flag)
			return false
		}
		return true
	}
	dup := func(flag string, seen bool) bool {
		if seen {
			opt.dupReject = fmt.Sprintf("kp-cred-check: REJEITADO — %s informado mais de uma vez", flag)
			return true
		}
		return false
	}
	for i := 0; i < len(args); i++ {
		switch args[i] {
		case "-h", "--help":
			opt.help = true
			return opt
		case "--target":
			if !need("--target", i) {
				return opt
			}
			if dup("--target", opt.targetSeen) {
				return opt
			}
			opt.target = args[i+1]
			opt.targetSeen = true
			i++
		case "--path":
			if !need("--path", i) {
				return opt
			}
			if dup("--path", opt.pathSeen) {
				return opt
			}
			opt.loginPath = args[i+1]
			opt.pathSeen = true
			i++
		case "--user":
			if !need("--user", i) {
				return opt
			}
			if dup("--user", opt.userSeen) {
				return opt
			}
			opt.user = args[i+1]
			opt.userSeen = true
			i++
		case "--password":
			if !need("--password", i) {
				return opt
			}
			if dup("--password", opt.passwordSeen) {
				return opt
			}
			opt.password = args[i+1]
			opt.passwordSeen = true
			i++
		case "--user-field":
			if !need("--user-field", i) {
				return opt
			}
			if dup("--user-field", opt.userFieldSeen) {
				return opt
			}
			opt.userField = args[i+1]
			opt.userFieldSeen = true
			i++
		case "--password-field":
			if !need("--password-field", i) {
				return opt
			}
			if dup("--password-field", opt.passFieldSeen) {
				return opt
			}
			opt.passwordField = args[i+1]
			opt.passFieldSeen = true
			i++
		case "--confirmo-teste-unico":
			opt.confirmCLI = true
		case "--allow-http":
			opt.allowHTTP = true
		default:
			opt.usage = "kp-cred-check: opção desconhecida: " + args[i]
			return opt
		}
	}
	return opt
}

func validateSingleTarget(t string) (bool, string) {
	if multiTargetRE.MatchString(t) {
		return false, fmt.Sprintf("kp-cred-check: REJEITADO — \"%s\" contém vírgula/asterisco/barra/espaço (padrão de múltiplos alvos ou CIDR)\n", t)
	}
	if dottedQuadRE.MatchString(t) {
		parts := strings.Split(t, ".")
		if len(parts) != 4 {
			return false, fmt.Sprintf("kp-cred-check: REJEITADO — \"%s\" não parece IP único nem hostname válido\n", t)
		}
		for _, p := range parts {
			o, err := strconv.Atoi(p)
			if err != nil || o < 0 || o > 255 {
				return false, fmt.Sprintf("kp-cred-check: REJEITADO — octeto IPv4 inválido em \"%s\"\n", t)
			}
		}
		return true, ""
	}
	if numericRangeRE.MatchString(t) {
		return false, fmt.Sprintf("kp-cred-check: REJEITADO — \"%s\" parece faixa/CIDR de IP (ex: x.x.x.x-y), não um único alvo\n", t)
	}
	if hostnameRE.MatchString(t) {
		return true, ""
	}
	return false, fmt.Sprintf("kp-cred-check: REJEITADO — \"%s\" não parece IP único nem hostname válido\n", t)
}

func validateSingleLiteral(flag, value string) (bool, string) {
	if value == "" {
		return false, fmt.Sprintf("kp-cred-check: REJEITADO — --%s vazio (exatamente um valor literal obrigatório)\n", flag)
	}
	if strings.Contains(value, ",") {
		return false, fmt.Sprintf("kp-cred-check: REJEITADO — --%s contém vírgula (padrão de lista/wordlist não permitido)\n", flag)
	}
	for _, r := range value {
		if r == ' ' || r == '\t' || r == '\n' || r == '\r' {
			return false, fmt.Sprintf("kp-cred-check: REJEITADO — --%s contém espaço ou quebra de linha (um valor por flag)\n", flag)
		}
	}
	if strings.HasPrefix(value, "@") {
		return false, fmt.Sprintf("kp-cred-check: REJEITADO — --%s começa com '@' (leitura de arquivo proibida)\n", flag)
	}
	if strings.HasPrefix(value, "-") {
		maybe := strings.TrimPrefix(value, "-")
		if _, err := os.Stat(maybe); err == nil {
			return false, fmt.Sprintf("kp-cred-check: REJEITADO — --%s parece referência a arquivo (use valor literal na CLI)\n", flag)
		}
	}
	return true, ""
}

func validateLoginPath(path string) (bool, string) {
	if ok, msg := validateSingleLiteral("path", path); !ok {
		return false, msg
	}
	if !strings.HasPrefix(path, "/") {
		return false, "kp-cred-check: REJEITADO — --path deve ser caminho absoluto começando com '/' (ex: /login)\n"
	}
	if strings.Contains(path, "..") {
		return false, "kp-cred-check: REJEITADO — --path contém '..' (traversal proibido)\n"
	}
	return true, ""
}

func passwordAuditDigest(pw string) string {
	sum := sha256.Sum256([]byte(pw))
	h := hex.EncodeToString(sum[:])
	if len(h) > 12 {
		return h[:12]
	}
	return h
}

func maskSecretPreview(secret string) string {
	n := len(secret)
	if n == 0 {
		return "(vazio)"
	}
	if n == 1 {
		return fmt.Sprintf("* (%d caractere)", n)
	}
	runes := []rune(secret)
	return fmt.Sprintf("%s***%s (%d caracteres)", string(runes[0]), string(runes[len(runes)-1]), n)
}

func buildLoginURL(target, loginPath string, allowHTTP bool) string {
	scheme := "https"
	if allowHTTP {
		scheme = "http"
	}
	path := loginPath
	if path != "/" {
		path = strings.TrimRight(path, "/")
	}
	return scheme + "://" + target + path
}

func detectRateLimit(httpCode, body string) bool {
	if httpCode == "429" {
		return true
	}
	return rateLimitRE.MatchString(body)
}

func classifyResult(httpCode, body string) string {
	if detectRateLimit(httpCode, body) {
		return "rate_limited"
	}
	if httpCode == "000" || httpCode == "" {
		return "timeout"
	}
	switch httpCode {
	case "200", "204", "302", "303":
		if loginFailedRE.MatchString(body) {
			return "login_failed"
		}
		return "login_success"
	}
	return "login_failed"
}

func parseHTTPCode(headers string) string {
	for _, line := range strings.Split(headers, "\n") {
		line = strings.TrimRight(line, "\r")
		if httpStatusLine.MatchString(line) {
			fields := strings.Fields(line)
			if len(fields) >= 2 {
				return fields[1]
			}
		}
	}
	return "000"
}

func which(name string) string {
	p, err := exec.LookPath(name)
	if err != nil {
		return ""
	}
	return p
}

func repoRoot(argv0 string) string {
	dir := filepath.Dir(argv0)
	abs, err := filepath.Abs(dir)
	if err != nil {
		abs = dir
	}
	cur := abs
	for i := 0; i < 8; i++ {
		if _, err := os.Stat(filepath.Join(cur, "go", "kp-cred-check", "go.mod")); err == nil { //#nosec G703 -- credential-check: curl argv KP-built (follow-redirect rejected = SSRF guard); redact bin resolved; paths are curl temp output / repo-root probe / operator env
			return cur
		}
		parent := filepath.Dir(cur)
		if parent == cur {
			break
		}
		cur = parent
	}
	return filepath.Clean(filepath.Join(abs, "..", ".."))
}

func resolveRedactBin(argv0 string) (string, error) {
	if p := which("kp-redact"); p != "" {
		return p, nil
	}
	cand := filepath.Join(filepath.Dir(argv0), "kp-redact")
	if st, err := os.Stat(cand); err == nil && !st.IsDir() { //#nosec G703 -- credential-check: curl argv KP-built (follow-redirect rejected = SSRF guard); redact bin resolved; paths are curl temp output / repo-root probe / operator env
		return cand, nil
	}
	cand = filepath.Join(repoRoot(argv0), "bin", "kp-redact")
	if st, err := os.Stat(cand); err == nil && !st.IsDir() { //#nosec G703 -- credential-check: curl argv KP-built (follow-redirect rejected = SSRF guard); redact bin resolved; paths are curl temp output / repo-root probe / operator env
		return cand, nil
	}
	return "", fmt.Errorf("kp-cred-check: ERRO: kp-redact ausente em %s — abortando", cand)
}

func emitRedacted(redactBin, line string, out io.Writer) {
	cmd := exec.Command(redactBin)
	cmd.Stdin = strings.NewReader(line + "\n")
	cmd.Stdout = out
	cmd.Stderr = os.Stderr
	_ = cmd.Run()
}

func curlArgv(timeout int, headersFile, bodyFile, userField, user, passField, password, url string) []string {
	curl := []string{
		"curl", "-sS", "-k", "-D", headersFile, "--max-time", strconv.Itoa(timeout),
		"-X", "POST",
		"--data-urlencode", userField + "=" + user,
		"--data-urlencode", passField + "=" + password,
		url, "-o", bodyFile,
	}
	if which("timeout") != "" {
		return append([]string{"timeout", strconv.Itoa(timeout) + "s"}, curl...)
	}
	return curl
}

func hasRedirectFlag(argv []string) bool {
	for _, a := range argv {
		if a == "-L" || a == "--location" {
			return true
		}
	}
	return false
}

func runCredCheck(args []string, argv0 string, stdout, stderr io.Writer) int {
	opt := parseArgs(args)
	if opt.help {
		fmt.Fprint(stdout, usageText)
		return exitOK
	}
	if opt.usage != "" {
		fmt.Fprintln(stderr, opt.usage)
		fmt.Fprint(stderr, usageText)
		return exitUsage
	}
	if opt.dupReject != "" {
		fmt.Fprintln(stderr, opt.dupReject)
		return exitRejected
	}
	if opt.target == "" || opt.loginPath == "" || opt.user == "" || opt.password == "" {
		fmt.Fprintln(stderr, "kp-cred-check: --target, --path, --user e --password são obrigatórios")
		fmt.Fprint(stderr, usageText)
		return exitUsage
	}
	if ok, msg := validateSingleTarget(opt.target); !ok {
		fmt.Fprint(stderr, msg)
		return exitRejected
	}
	fmt.Fprintf(stderr, "kp-cred-check: alvo validado = %s (único, sem CIDR/wildcard/lista)\n", opt.target)
	if ok, msg := validateSingleLiteral("user", opt.user); !ok {
		fmt.Fprint(stderr, msg)
		return exitRejected
	}
	if ok, msg := validateSingleLiteral("password", opt.password); !ok {
		fmt.Fprint(stderr, msg)
		return exitRejected
	}
	if ok, msg := validateLoginPath(opt.loginPath); !ok {
		fmt.Fprint(stderr, msg)
		return exitRejected
	}
	if ok, msg := validateSingleLiteral("user-field", opt.userField); !ok {
		fmt.Fprint(stderr, msg)
		return exitRejected
	}
	if ok, msg := validateSingleLiteral("password-field", opt.passwordField); !ok {
		fmt.Fprint(stderr, msg)
		return exitRejected
	}

	if os.Getenv("KP_ZERO_CRED_CHECK_TIMEOUT") != "" {
		fmt.Fprintln(stderr, "kp-cred-check: aviso — KP_ZERO_CRED_CHECK_TIMEOUT está deprecated, use KP_CRED_CHECK_TIMEOUT")
	}
	timeout := 30
	if t := os.Getenv("KP_CRED_CHECK_TIMEOUT"); t != "" {
		if n, err := strconv.Atoi(t); err == nil && n > 0 {
			timeout = n
		}
	} else if t := os.Getenv("KP_ZERO_CRED_CHECK_TIMEOUT"); t != "" {
		if n, err := strconv.Atoi(t); err == nil && n > 0 {
			timeout = n
		}
	}

	redactBin, err := resolveRedactBin(argv0)
	if err != nil {
		fmt.Fprintln(stderr, err.Error())
		return exitMissingTool
	}

	url := buildLoginURL(opt.target, opt.loginPath, opt.allowHTTP)
	confirmed := opt.confirmCLI || os.Getenv("KP_CRED_CHECK_CONFIRM") == "1"
	if !confirmed {
		mask := maskSecretPreview(opt.password)
		fmt.Fprintln(stderr, "kp-cred-check: RECUSADO — teste de credencial requer confirmação explícita do executor.")
		fmt.Fprintln(stderr, "kp-cred-check: PREVIEW (nenhuma requisição foi enviada)")
		fmt.Fprintf(stderr, "  alvo: %s (único, validado)\n", opt.target)
		fmt.Fprintf(stderr, "  path: %s\n", opt.loginPath)
		fmt.Fprintf(stderr, "  user: %s\n", opt.user)
		fmt.Fprintf(stderr, "  password: %s\n", mask)
		fmt.Fprintf(stderr, "  URL: %s\n", url)
		fmt.Fprintf(stderr, "  campos POST: %s=%s, %s=%s\n", opt.userField, opt.user, opt.passwordField, mask)
		fmt.Fprintln(stderr, "  tentativas HTTP: 1 (sem retry automático; sem follow -L)")
		fmt.Fprintf(stderr, "  timeout: %ds\n", timeout)
		fmt.Fprintln(stderr, "Confirme com --confirmo-teste-unico ou KP_CRED_CHECK_CONFIRM=1")
		return exitRejected
	}

	if which("curl") == "" {
		fmt.Fprintln(stderr, "kp-cred-check: curl não instalado — abortando")
		return exitMissingTool
	}

	ts := time.Now().Format(time.RFC3339)
	digest := passwordAuditDigest(opt.password)
	fmt.Fprintln(stderr, "kp-cred-check: AVISO — teste de UM par user/password anunciado; não é varredura de credenciais")
	emitRedacted(redactBin, "=== kp-cred-check (opt-in cred test): "+opt.target+" ===", stdout)
	emitRedacted(redactBin, "  URL: "+url, stdout)

	headersFile, err := os.CreateTemp("", "kp-cred-headers-*")
	if err != nil {
		fmt.Fprintln(stderr, "kp-cred-check: não foi possível criar temp")
		return exitRejected
	}
	headersPath := headersFile.Name()
	_ = headersFile.Close()
	bodyFile, err := os.CreateTemp("", "kp-cred-body-*")
	if err != nil {
		_ = os.Remove(headersPath)
		return exitRejected
	}
	bodyPath := bodyFile.Name()
	_ = bodyFile.Close()
	defer func() {
		_ = os.Remove(headersPath)
		_ = os.Remove(bodyPath)
	}()

	argv := curlArgv(timeout, headersPath, bodyPath, opt.userField, opt.user, opt.passwordField, opt.password, url)
	if hasRedirectFlag(argv) {
		fmt.Fprintln(stderr, "kp-cred-check: recusa interna — argv curl contém follow-redirect")
		return exitRejected
	}
	cmd := exec.Command(argv[0], argv[1:]...) //#nosec G204 -- credential-check: curl argv KP-built (follow-redirect rejected = SSRF guard); redact bin resolved; paths are curl temp output / repo-root probe / operator env
	var errBuf bytes.Buffer
	cmd.Stderr = &errBuf
	curlStatus := 0
	if err := cmd.Run(); err != nil {
		if ee, ok := err.(*exec.ExitError); ok {
			curlStatus = ee.ExitCode()
		} else {
			curlStatus = 1
		}
	}

	headerBytes, _ := os.ReadFile(headersPath) //#nosec G304 -- credential-check: curl argv KP-built (follow-redirect rejected = SSRF guard); redact bin resolved; paths are curl temp output / repo-root probe / operator env
	httpCode := parseHTTPCode(string(headerBytes))
	bodyBytes, _ := os.ReadFile(bodyPath) //#nosec G304 -- credential-check: curl argv KP-built (follow-redirect rejected = SSRF guard); redact bin resolved; paths are curl temp output / repo-root probe / operator env
	body := string(bodyBytes)
	result := classifyResult(httpCode, body)
	rateFlag := "false"
	if result == "rate_limited" {
		rateFlag = "true"
	}

	audit := fmt.Sprintf(
		"AUDIT: timestamp=%s target=%s path=%s user=%s password_digest=%s user_field=%s password_field=%s url=%s http_code=%s rate_limit=%s result=%s",
		ts, opt.target, opt.loginPath, opt.user, digest, opt.userField, opt.passwordField, url, httpCode, rateFlag, result,
	)
	emitRedacted(redactBin, audit, stdout)
	if af := os.Getenv("KP_CRED_CHECK_AUDIT_FILE"); af != "" {
		f, err := os.OpenFile(af, os.O_APPEND|os.O_CREATE|os.O_WRONLY, 0o600) //#nosec G703,G304 -- credential-check: curl argv KP-built (follow-redirect rejected = SSRF guard); redact bin resolved; paths are curl temp output / repo-root probe / operator env
		if err == nil {
			emitRedacted(redactBin, audit, f)
			_ = f.Close()
		} else {
			fmt.Fprintln(stderr, "kp-cred-check: aviso — não foi possível append em KP_CRED_CHECK_AUDIT_FILE")
		}
	}
	emitRedacted(redactBin, "  HTTP: "+httpCode, stdout)
	rateWord := "não"
	if rateFlag == "true" {
		rateWord = "sim"
	}
	emitRedacted(redactBin, "  rate_limit: "+rateWord, stdout)
	emitRedacted(redactBin, "  interpretação: heurística mecânica ("+result+") — confirme manualmente", stdout)
	if len(bodyBytes) > 0 {
		emitRedacted(redactBin, "  --- corpo (truncado) ---", stdout)
		trunc := bodyBytes
		if len(trunc) > 8192 {
			trunc = trunc[:8192]
		}
		cmd := exec.Command(redactBin) //#nosec G204 -- credential-check: curl argv KP-built (follow-redirect rejected = SSRF guard); redact bin resolved; paths are curl temp output / repo-root probe / operator env
		cmd.Stdin = bytes.NewReader(trunc)
		var red bytes.Buffer
		cmd.Stdout = &red
		_ = cmd.Run()
		for _, line := range strings.Split(strings.TrimRight(red.String(), "\n"), "\n") {
			fmt.Fprintln(stdout, "    "+line)
		}
	}
	if result == "rate_limited" {
		emitRedacted(redactBin, "[!] kp-cred-check: resposta indica rate-limit ou lockout — NÃO repetir; investigar manualmente antes de nova tentativa", stdout)
	}
	if curlStatus != 0 && result == "timeout" {
		emitRedacted(redactBin, fmt.Sprintf("[!] kp-cred-check: timeout (%ds) ou erro curl (exit %d)", timeout, curlStatus), stdout)
	}
	emitRedacted(redactBin, "=== kp-cred-check: fim (alvo único: "+opt.target+"; tentativas HTTP: 1) ===", stdout)
	if result == "rate_limited" {
		return exitRateLimited
	}
	return exitOK
}
