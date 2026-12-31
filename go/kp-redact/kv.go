package main

import (
	"regexp"
	"strings"
)

// The key/value secrets (keen-platypus#533). Only the value is replaced: quotes, commas and brackets
// stay, so the redacted code keeps its syntax for the model that reads it. Never leaking the value
// comes first, keeping the syntax second: whenever the end of the value is not certain, the rest of
// the line goes (fail closed).

// lineState is what a line leaves to the next: a PEM block, or a string opened by a secret's value
// (triple quotes, a backtick) whose closing quote is on a later line.
type lineState struct {
	inKey bool
	openQ string
}

// redactKVSecrets replaces the value of every key/value secret of the line. The rest of the line is
// scanned again from the end of each value, so a value never hides a secret after it.
func redactKVSecrets(line string, st *lineState) string {
	var b strings.Builder
	pos := 0
	for pos < len(line) && st.openQ == "" {
		m := rKVKey.FindStringSubmatchIndex(line[pos:])
		if m == nil {
			break
		}
		for k := range m {
			if m[k] >= 0 {
				m[k] += pos
			}
		}
		b.WriteString(line[pos:m[0]])
		b.WriteString(line[m[2]:m[7]]) // key, its closing quote, the separator
		sep := strings.TrimSpace(line[m[6]:m[7]])
		// a key in a comment still has its value redacted (an old password in a comment is still a
		// password); the comment only keeps an unclosed quote from swallowing the next lines (kvQuoted)
		pos = kvValue(&b, line, m[7], sep, line[:m[0]], m[2], st)
	}
	if pos < len(line) {
		b.WriteString(line[pos:])
	}
	return b.String()
}

// keyFieldInComment: the secret key lies in a # or // comment, not real code. Only a comment for
// certain counts: the marker outside any quote, at the start of the content (after the diff mark or
// the excerpt number) or after a blank. `"step #1"`, `$#` and `#[cfg]` are code, and a wrong "comment"
// would let an unclosed quote's next lines go out raw (fail closed: a wrong "code" only hides them).
func keyFieldInComment(line string, keyStart int) bool {
	if keyStart < 0 || keyStart > len(line) {
		return false
	}
	pre := line[:keyStart]
	content := len(rContPrefix.FindString(pre))
	var q byte
	for i := 0; i < len(pre); i++ {
		c := pre[i]
		if q != 0 {
			if c == '\\' {
				i++
			} else if c == q {
				q = 0
			}
			continue
		}
		if isQuote(c) {
			q = c
			continue
		}
		atWord := i == content || (i > 0 && (pre[i-1] == ' ' || pre[i-1] == '\t'))
		if !atWord {
			continue
		}
		if c == '#' && (i+1 >= len(pre) || pre[i+1] != '[') {
			return true
		}
		if strings.HasPrefix(pre[i:], "//") {
			return true
		}
	}
	return false
}

// a whole call on os, with its closing ')' (A1 of the review of #537: `os.SEGREDO(TAIL` is still text of the
// secret, so the value goes whole); Go names (`os.Exit(1)`) count too
var rOsCall = regexp.MustCompile(`^os\.[A-Za-z_][A-Za-z_0-9.]*\([^)]*\)`)

// codeStmtAfterSemicolon: a bare secret value ends at ';' when later tokens look like code.
func codeStmtAfterSemicolon(line string, valStart int) (end int, ok bool) {
	semi := strings.Index(line[valStart:], ";")
	if semi < 0 {
		return 0, false
	}
	after := strings.TrimLeft(line[valStart+semi+1:], " \t")
	if after == "" || strings.HasPrefix(after, "#") || strings.HasPrefix(after, "//") {
		return 0, false
	}
	for _, p := range []string{"import ", "from ", "def ", "class ", "if ", "return ", "raise ", "exec(", "eval(", "const ", "let ", "var "} {
		if strings.HasPrefix(after, p) {
			return valStart + semi, true
		}
	}
	// a call on os (`os.system(`), never `os.` glued to more text of the secret
	if rOsCall.MatchString(after) {
		return valStart + semi, true
	}
	// the bare `pass` statement, never a word that starts with it (`Sup3r;passw0rd` is one secret)
	if after == "pass" || (strings.HasPrefix(after, "pass") && strings.IndexByte(" \t\r;#", after[4]) >= 0) {
		return valStart + semi, true
	}
	return 0, false
}

// kvValue writes the redacted value that starts at s and returns where the value ends.
func kvValue(b *strings.Builder, line string, s int, sep, before string, keyStart int, st *lineState) int {
	if sep == ":" {
		if a := rTypeAnn.FindString(line[s:]); a != "" && typeAnnName(a) && s+len(a) < len(line) &&
			!strings.HasPrefix(line[s+len(a):], "=") && !strings.HasPrefix(line[s+len(a):], ">") {
			b.WriteString(a)
			s += len(a)
		}
	}
	if s < len(line) && (isQuote(line[s]) || rStrPrefix.MatchString(line[s:])) {
		return kvQuoted(b, line, s, keyStart, st)
	}
	return kvBare(b, line, s, sep, before)
}

// typeAnnName: every name of the annotation (each member of a union, each name inside the brackets)
// is a type a secret is declared with. Any other word could be the start of a YAML or ini value
// (`pwd: abc = x`) or text of the secret (`Optional[hunter2]`): the value then goes whole (fail closed).
func typeAnnName(a string) bool {
	names := rAnnName.FindAllString(a, -1)
	if len(names) == 0 {
		return false
	}
	for _, n := range names {
		switch n {
		case "str", "string", "String", "bytes", "SecretStr", "SecretBytes", "Secret", "Optional", "Final",
			"ClassVar", "Union", "Any", "object", "Text", "CharSequence", "typing.Optional", "typing.Final",
			"None", "null", "undefined":
		default:
			return false
		}
	}
	return true
}

func isQuote(c byte) bool { return c == '"' || c == '\'' || c == '`' }

// stringPiece reads the string that starts at s (after an optional r/b/f/u prefix). It returns the
// prefix with the opening quote, the closing quote, the inner text and the end; closed is false when
// the string does not close on this line.
func stringPiece(line string, s int) (open, closeQ, inner string, end int, closed bool) {
	p := s
	for p < len(line) && !isQuote(line[p]) {
		p++
	}
	q := line[p : p+1]
	if q != "`" && (strings.HasPrefix(line[p:], `"""`) || strings.HasPrefix(line[p:], "'''")) {
		q = line[p : p+3]
	}
	open = line[s : p+len(q)]
	i := p + len(q)
	if len(q) == 3 || q == "`" {
		if j := strings.Index(line[i:], q); j >= 0 {
			return open, q, line[i : i+j], i + j + len(q), true
		}
		return open, q, line[i:], len(line), false
	}
	for j := i; j < len(line); j++ {
		switch line[j] {
		case '\\':
			j++
		case q[0]:
			return open, q, line[i:j], j + 1, true
		}
	}
	return open, q, line[i:], len(line), false
}

// kvQuoted: a quoted value, with string concatenation ("a" "b", "a" + "b") taken as one value.
func kvQuoted(b *strings.Builder, line string, s int, keyStart int, st *lineState) int {
	for {
		open, q, inner, end, closed := stringPiece(line, s)
		b.WriteString(open)
		if rMarkerValue.MatchString(inner) && closed {
			b.WriteString(inner)
		} else {
			b.WriteString(secretMark)
		}
		if !closed {
			if (len(q) == 3 || q == "`") && !keyFieldInComment(line, keyStart) {
				st.openQ = q // the next lines are the value until the closing quote
			}
			return len(line)
		}
		if next := concatNext(line, end); next > 0 {
			b.WriteString(q)
			b.WriteString(line[end:next])
			s = next
			continue
		}
		if gluedAfter(line, end) {
			return len(line) // more text glued to the closing quote: fail closed
		}
		b.WriteString(q)
		return end
	}
}

// concatNext returns where the next string of a concatenation starts, or 0.
func concatNext(line string, end int) int {
	i := end
	for i < len(line) && (line[i] == ' ' || line[i] == '\t') {
		i++
	}
	if i < len(line) && line[i] == '+' {
		i++
		for i < len(line) && (line[i] == ' ' || line[i] == '\t') {
			i++
		}
	}
	if i < len(line) && (isQuote(line[i]) || rStrPrefix.MatchString(line[i:])) {
		return i
	}
	return 0
}

// gluedAfter: after a closed value, a run of structural punctuation must end the line or be
// followed by a blank; anything else is text glued to the value (`"abc":tail`).
func gluedAfter(line string, end int) bool {
	i := end
	for i < len(line) && strings.IndexByte(",;:)]}", line[i]) >= 0 {
		i++
	}
	// compact text with no blank (`"a","b"`) is what the old \S+ took whole: it still goes (fail closed)
	return i < len(line) && strings.IndexByte(" \t\r", line[i]) < 0
}

// kvBare: a value without quotes. In code (the token ends in the structure of the line: a comma or a
// closer with an opener on its left, a ';' at the end) only the token goes; a token followed by a
// comment or the end of the line goes alone; otherwise the value runs to the end of the line (YAML
// and ini values with blanks), less a trailing comment and the closers of the line.
func kvBare(b *strings.Builder, line string, s int, sep, before string) int {
	// a marker passes only whole and ended (a blank, a closer, the end of the line): text glued to it
	// is a value like any other (`[REDACTED:x]secret`)
	if m := rMarkerHead.FindString(line[s:]); m != "" {
		if e := s + len(m); e == len(line) || strings.IndexByte(" \t\r,;)]}", line[e]) >= 0 {
			b.WriteString(m)
			return e
		}
	}
	e := s
	for e < len(line) && line[e] != ' ' && line[e] != '\t' && line[e] != '\r' {
		e++
	}
	if e == s {
		return s
	}
	if end, ok := codeStmtAfterSemicolon(line, s); ok {
		e = end
	} else {
		rest := line[e:]
		trimmed := strings.TrimLeft(rest, " \t\r")
		if sep != "==" && trimmed != "" && !strings.HasPrefix(trimmed, "#") && !strings.HasPrefix(trimmed, "//") {
			if _, tail := splitValueTail(line[s:e], before, e == len(line)); tail == "" {
				e = len(line)
				if c := commentStart(line[s:]); c >= 0 {
					e = s + c
				}
				for e > s && (line[e-1] == ' ' || line[e-1] == '\t' || line[e-1] == '\r') {
					e--
				}
			}
		}
	}
	_, tail := splitValueTail(line[s:e], before, strings.TrimRight(line[e:], " \t\r") == "")
	b.WriteString(secretMark)
	b.WriteString(tail)
	return e
}

// commentStart: the start of a " #" or " //" comment in v, or -1.
func commentStart(v string) int {
	best := -1
	for _, c := range []string{" #", "\t#", " //", "\t//"} {
		if i := strings.Index(v, c); i >= 0 && (best < 0 || i < best) {
			best = i
		}
	}
	return best
}

// splitValueTail hands back the trailing structure of a bare value, never more than the line can
// explain (keen-platypus#533, S3): a closer only while an opener of its kind on the left of the key
// is still unmatched and the value does not open it itself (`os.environ["X"]` stays whole); a comma
// only inside an opener; a ';' only at the end of the line. `password=hunter2)))` keeps the ')'s.
func splitValueTail(v, before string, atEOL bool) (body, tail string) {
	avail := map[byte]int{'(': unmatched(before, '(', ')'), '[': unmatched(before, '[', ']'),
		'{': unmatched(before, '{', '}')}
	inside := avail['('] + avail['['] + avail['{']
	body = v
	for body != "" {
		c := body[len(body)-1]
		var open byte
		switch c {
		case ';':
			if !atEOL || tail != "" {
				return body, tail
			}
		case ',':
			if inside == 0 {
				return body, tail
			}
		case ')':
			open = '('
		case ']':
			open = '['
		case '}':
			open = '{'
		default:
			return body, tail
		}
		if open != 0 {
			if strings.Count(body, string(open)) >= strings.Count(body, string(c)) || avail[open] == 0 {
				return body, tail
			}
			avail[open]--
		}
		tail = string(c) + tail
		body = body[:len(body)-1]
	}
	return body, tail
}

// unmatched counts the openers of a kind in s that no closer matched.
func unmatched(s string, open, closer byte) int {
	n := 0
	for i := 0; i < len(s); i++ {
		switch s[i] {
		case open:
			n++
		case closer:
			if n > 0 {
				n--
			}
		}
	}
	return n
}

// continueOpenString handles a line inside a secret's string opened on an earlier line: everything
// up to the closing quote is the secret. The line keeps its prefix (indentation, "<n>|", the diff
// mark), so each input line gives one output line with a marker. ok=false: the line is a strict
// boundary at column 0 (a hunk header with its numbers, a "diff --git" header, a line that is only the
// prompt's fence) and the string is dropped, so a closing quote outside the excerpt never swallows the
// rest of the prompt. A line of content never has that shape at column 0 (a diff line starts with its
// mark, an excerpt line with "<n>|"); anything looser ("--- ", "### ", an indented fence) is the secret.
func continueOpenString(line string, st *lineState) (out string, rest string, ok bool) {
	if rBoundary.MatchString(line) {
		st.openQ = ""
		return "", line, false
	}
	prefix := rContPrefix.FindString(line)
	i := strings.Index(line[len(prefix):], st.openQ)
	if i < 0 {
		return prefix + secretMark, "", true
	}
	q := st.openQ
	st.openQ = ""
	return prefix + secretMark + q, line[len(prefix)+i+len(q):], true
}
