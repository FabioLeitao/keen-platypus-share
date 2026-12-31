package kpreview

import (
	"bufio"
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"regexp"
)

// The run log of kp-review-phased (--log-dir, docs/desenho/5.28.md, contracts 1 to 4, keen-platypus#504):
// JSON Lines, version 1, schemas/kp-phased-run-log.v1.schema.json. One line per tool or model call and a last
// line with the result; only enums, numbers and the allowlist of the command reach it.

var (
	phasedLogAtRe      = regexp.MustCompile(`^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$`)
	phasedLogStageRe   = regexp.MustCompile(`^[A-Za-z0-9._-]{1,64}$`)
	phasedLogArgRe     = regexp.MustCompile(`^[A-Za-z0-9_-]{1,40}$`)
	phasedLogCmdElemRe = regexp.MustCompile(`^(<exe>|<v>|--?[A-Za-z][A-Za-z0-9-]{0,39}(=<v>)?|[A-Za-z0-9._-]{1,64})$`)
	phasedLogCmdMoreRe = regexp.MustCompile(`^<\+[0-9]{1,6}>$`)
)

const (
	phasedLogCmdMax  = 64
	phasedLogLineMax = 64 * 1024
)

func PhasedLogEvents() []string  { return []string{"start", "call", "tier0", "outcome"} }
func PhasedLogKinds() []string   { return []string{"tool", "model"} }
func PhasedLogEntries() []string { return []string{"pr", "base", "issue", "ports"} }
func PhasedLogToolStages() []string {
	return []string{"prep", "stage1", "tier0", "stage2"}
}
func PhasedLogToolResults() []string { return []string{"ok", "failed"} }
func PhasedLogToolReasons() []string { return []string{"spawn_failed", "timeout", "exit_nonzero"} }
func PhasedLogTransports() []string  { return []string{"exec", "acp"} }
func PhasedLogModelResults() []string {
	return []string{"ok", "invalid", "failed", "skipped"}
}

// PhasedLogModelFailedReasons: the classes of the 5.24 contract 1 (format_error is the result invalid).
func PhasedLogModelFailedReasons() []string {
	out := []string{}
	for _, c := range AllPhasedFailureClasses() {
		if c != PhasedFailureFormatError {
			out = append(out, string(c))
		}
	}
	return out
}

// PhasedLogModelSkippedReasons: the gates of the RunLadder, in its order.
func PhasedLogModelSkippedReasons() []string {
	return []string{"family_table", "no_tools", "breaker_open", "external_not_authorized", "redaction_failed",
		"budget_exhausted"}
}

// PhasedRefusalReasons: the reasons of a refusal before stage 2 (contract 4).
func PhasedRefusalReasons() []string {
	return []string{"usage_error", "config_error", "tool_missing", "family_table_refused", "gh_failed",
		"checkout_missing", "repo_mismatch", "ref_mismatch", "prep_failed", "stage1_failed", "tier0_required",
		"diff_unavailable", "unclassified"}
}

// phasedLogLine is the union of the fields of every line; the keys of each ev are checked apart.
type phasedLogLine struct {
	V          int      `json:"v"`
	Ev         string   `json:"ev"`
	TMs        int64    `json:"t_ms"`
	At         string   `json:"at"`
	Entry      string   `json:"entry"`
	Pid        int64    `json:"pid"`
	Kind       string   `json:"kind"`
	Stage      string   `json:"stage"`
	Cmd        []string `json:"cmd"`
	Exit       int      `json:"exit"`
	Ms         int64    `json:"ms"`
	Result     string   `json:"result"`
	Reason     *string  `json:"reason"`
	Tier       int      `json:"tier"`
	Profile    string   `json:"profile"`
	Transport  string   `json:"transport"`
	State      string   `json:"state"`
	Cause      string   `json:"cause"`
	Refused    bool     `json:"refused"`
	Arg        string   `json:"arg"`
	Status     string   `json:"status"`
	Conclusive bool     `json:"conclusive"`
	Reasons    []string `json:"reasons"`
	Tier0      string   `json:"tier0"`
	Job        int      `json:"job"`
	Slot       int      `json:"slot"`
}

// ValidatePhasedRunLog checks every line of a run log against the contract: start first and once, outcome
// (when there is one) last, every line one of the four kinds with only its fields. The error never quotes
// a line, only its number and the field.
func ValidatePhasedRunLog(r io.Reader) error {
	sc := bufio.NewScanner(r)
	sc.Buffer(make([]byte, 0, 4096), phasedLogLineMax)
	n := 0
	sawOutcome := false
	for sc.Scan() {
		raw := sc.Bytes()
		n++
		if len(bytes.TrimSpace(raw)) == 0 {
			return fmt.Errorf("linha %d: vazia", n)
		}
		for _, b := range raw {
			if b >= 0x80 {
				return fmt.Errorf("linha %d: byte fora do ASCII", n)
			}
		}
		if sawOutcome {
			return fmt.Errorf("linha %d: depois da linha outcome", n)
		}
		ev, err := validatePhasedLogLine(raw)
		if err != nil {
			return fmt.Errorf("linha %d: %w", n, err)
		}
		if (n == 1) != (ev == "start") {
			return fmt.Errorf("linha %d: start é a 1ª linha, e só ela", n)
		}
		sawOutcome = ev == "outcome"
	}
	if err := sc.Err(); err != nil {
		return fmt.Errorf("leitura: linha longa demais ou ilegível")
	}
	if n == 0 {
		return errors.New("log vazio")
	}
	return nil
}

func validatePhasedLogLine(raw []byte) (string, error) {
	var keys map[string]json.RawMessage
	if err := json.Unmarshal(raw, &keys); err != nil {
		return "", errors.New("não é um objeto JSON")
	}
	dec := json.NewDecoder(bytes.NewReader(raw))
	dec.DisallowUnknownFields()
	var l phasedLogLine
	if err := dec.Decode(&l); err != nil {
		return "", errors.New("campo desconhecido ou de tipo errado")
	}
	if l.V != 1 {
		return "", errors.New("v: deve ser 1")
	}
	if l.TMs < 0 {
		return "", errors.New("t_ms: negativo")
	}
	var allowed, required []string
	common := []string{"v", "ev", "t_ms"}
	switch l.Ev {
	case "start":
		required = []string{"at", "entry", "pid"}
		if !phasedLogAtRe.MatchString(l.At) || !inStrings(l.Entry, PhasedLogEntries()) || l.Pid < 0 {
			return "", errors.New("start: at, entry ou pid inválido")
		}
	case "call":
		var err error
		allowed, required, err = validatePhasedLogCall(&l, keys)
		if err != nil {
			return "", err
		}
	case "tier0":
		required = []string{"state", "ms"}
		allowed = []string{"cause"}
		if err := validatePhasedTier0StateCause(l.State, phasedOptStr(keys, "cause", l.Cause)); err != nil {
			return "", err
		}
		if l.Ms < 0 {
			return "", errors.New("tier0.ms: negativo")
		}
	case "outcome":
		var err error
		allowed, required, err = validatePhasedLogOutcome(&l, keys)
		if err != nil {
			return "", err
		}
	default:
		return "", errors.New("ev: fora do enum")
	}
	if err := phasedLogKeys(keys, append(common, required...), allowed); err != nil {
		return "", err
	}
	return l.Ev, nil
}

func validatePhasedLogCall(l *phasedLogLine, keys map[string]json.RawMessage) ([]string, []string, error) {
	reason := ""
	if l.Reason != nil {
		reason = *l.Reason
	}
	_, hasReason := keys["reason"]
	switch l.Kind {
	case "tool":
		if !inStrings(l.Stage, PhasedLogToolStages()) || !inStrings(l.Result, PhasedLogToolResults()) {
			return nil, nil, errors.New("call tool: stage ou result fora do enum")
		}
		if l.Exit < -1 || l.Ms < 0 {
			return nil, nil, errors.New("call tool: exit ou ms inválido")
		}
		if err := validatePhasedLogCmd(l.Cmd); err != nil {
			return nil, nil, err
		}
		if (l.Result == "failed") != hasReason || (hasReason && !inStrings(reason, PhasedLogToolReasons())) {
			return nil, nil, errors.New("call tool: reason só com failed, e do enum")
		}
		return []string{"reason"}, []string{"kind", "stage", "cmd", "exit", "ms", "result"}, nil
	case "model":
		if !phasedLogStageRe.MatchString(l.Stage) || l.Tier < 1 || l.Profile == "" || len(l.Profile) > 128 ||
			!inStrings(l.Transport, PhasedLogTransports()) || l.Ms < 0 {
			return nil, nil, errors.New("call model: stage, tier, profile, transport ou ms inválido")
		}
		var okReason bool
		switch l.Result {
		case "ok":
			okReason = !hasReason
		case "invalid":
			okReason = hasReason && reason == "format_error"
		case "failed":
			okReason = hasReason && inStrings(reason, PhasedLogModelFailedReasons())
		case "skipped":
			okReason = hasReason && inStrings(reason, PhasedLogModelSkippedReasons())
		default:
			return nil, nil, errors.New("call model: result fora do enum")
		}
		if !okReason {
			return nil, nil, errors.New("call model: reason não combina com result")
		}
		_, hasCmd := keys["cmd"]
		_, hasExit := keys["exit"]
		if hasCmd != hasExit {
			return nil, nil, errors.New("call model: cmd e exit andam juntos")
		}
		if hasCmd {
			if err := validatePhasedLogCmd(l.Cmd); err != nil {
				return nil, nil, err
			}
			if l.Exit < -1 {
				return nil, nil, errors.New("call model: exit inválido")
			}
		}
		_, hasJob := keys["job"]
		_, hasSlot := keys["slot"]
		if hasJob != hasSlot {
			return nil, nil, errors.New("call model: job e slot andam juntos")
		}
		if hasJob {
			if l.Job < 1 || l.Slot < 1 {
				return nil, nil, errors.New("call model: job ou slot inválido")
			}
		}
		return []string{"reason", "cmd", "exit", "job", "slot"}, []string{"kind", "stage", "tier", "profile",
			"transport", "ms", "result"}, nil
	default:
		return nil, nil, errors.New("call: kind fora do enum")
	}
}

func validatePhasedLogOutcome(l *phasedLogLine, keys map[string]json.RawMessage) ([]string, []string, error) {
	if l.Refused {
		if l.Reason == nil || !inStrings(*l.Reason, PhasedRefusalReasons()) {
			return nil, nil, errors.New("outcome: recusa sem reason do enum")
		}
		if _, has := keys["arg"]; has && !phasedLogArgRe.MatchString(l.Arg) {
			return nil, nil, errors.New("outcome: arg fora da gramática")
		}
		return []string{"arg"}, []string{"exit", "refused", "reason"}, nil
	}
	if _, has := keys["status"]; !has {
		return nil, []string{"exit", "refused"}, nil
	}
	if !phasedStatusAllowed(l.Status) {
		return nil, nil, errors.New("outcome: status fora do enum")
	}
	for _, why := range l.Reasons {
		if !phasedEnumIn(why, AllPhasedOutcomeReasons()) {
			return nil, nil, errors.New("outcome: reasons fora do enum")
		}
	}
	if l.Conclusive != (len(l.Reasons) == 0) {
		return nil, nil, errors.New("outcome: conclusive só sem reasons")
	}
	if len(l.Reasons) == 0 {
		if l.Reason != nil {
			return nil, nil, errors.New("outcome: reason nulo sem reasons")
		}
	} else if l.Reason == nil || *l.Reason != l.Reasons[0] {
		return nil, nil, errors.New("outcome: reason é reasons[0]")
	}
	if _, has := keys["tier0"]; has && !phasedEnumIn(l.Tier0, AllPhasedTier0States()) {
		return nil, nil, errors.New("outcome: tier0 fora do enum")
	}
	if raw, has := keys["reasons"]; !has || bytes.Equal(bytes.TrimSpace(raw), []byte("null")) {
		return nil, nil, errors.New("outcome: reasons obrigatório")
	}
	return []string{"tier0"}, []string{"exit", "refused", "status", "conclusive", "reason", "reasons"}, nil
}

// validatePhasedLogCmd: the allowlist of the command, never a raw value (contract 2).
func validatePhasedLogCmd(cmd []string) error {
	if len(cmd) == 0 || len(cmd) > phasedLogCmdMax+1 {
		return errors.New("cmd: vazio ou longo demais")
	}
	for i, e := range cmd {
		if i == len(cmd)-1 && i > 0 && phasedLogCmdMoreRe.MatchString(e) {
			continue
		}
		if !phasedLogCmdElemRe.MatchString(e) || (i == 0 && e == "<v>") {
			return fmt.Errorf("cmd[%d]: fora da gramática", i)
		}
	}
	if len(cmd) == phasedLogCmdMax+1 && !phasedLogCmdMoreRe.MatchString(cmd[phasedLogCmdMax]) {
		return errors.New("cmd: o 65º elemento é <+N>")
	}
	return nil
}

func phasedLogKeys(keys map[string]json.RawMessage, required, allowed []string) error {
	for _, k := range required {
		if _, ok := keys[k]; !ok {
			return fmt.Errorf("%s: obrigatório", k)
		}
	}
	for k := range keys {
		if !inStrings(k, required) && !inStrings(k, allowed) {
			return fmt.Errorf("%s: campo fora desta linha", k)
		}
	}
	return nil
}

// phasedOptStr: nil when the key is absent.
func phasedOptStr(keys map[string]json.RawMessage, key, v string) *string {
	if _, ok := keys[key]; !ok {
		return nil
	}
	return &v
}

func inStrings(s string, all []string) bool {
	for _, v := range all {
		if v == s {
			return true
		}
	}
	return false
}
