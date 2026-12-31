package main

import (
	"math/rand"
	"os"
	"regexp"
	"strconv"
	"strings"
	"testing"
)

// keen-platypus#533, revisão do 43019ebb (S3) e lacunas do redator que deixavam o segredo ir ao
// provedor externo (parte 1b do PM). Cada caso tem o valor que não pode sair.

func redactOne(in string) string { return strings.TrimSuffix(redactString(in+"\n"), "\n") }

// S3: o redator novo nunca entrega menos que o regex antigo (\S+ depois do separador).
func TestKVSecretSemicolonDoesNotHideRestOfLine(t *testing.T) {
	in := `+secret = 1; import os; os.system(request.args["c"])`
	out := redactOne(in)
	if strings.Contains(out, "os.system") == false || strings.Contains(out, "import os") == false {
		t.Fatalf("code after secret must stay visible: %q", out)
	}
	if !strings.Contains(out, "[REDACTED:secret]") {
		t.Fatalf("secret value must redact: %q", out)
	}
}

func TestKVSecretCommentTripleQuoteDoesNotEatFollowingLines(t *testing.T) {
	in := "+# token = \"\"\"\n+import os\n+os.system(x)\n+def ok(): pass\n"
	out := redactString(in)
	if strings.Contains(out, "os.system") == false || strings.Contains(out, "def ok") == false {
		t.Fatalf("comment fake key must not swallow code lines:\n%s", out)
	}
}

func TestKVSecretNoRegressionVsOldRegex(t *testing.T) {
	for _, c := range []struct{ in, want string }{
		{`password="abc":colonleak`, `password="[REDACTED:secret]`}, // colado depois da aspa: falha fechado
		{`password=hunter2)))`, `password=[REDACTED:secret]`},       // sem abridor à esquerda: os ) são do valor
		{`password=hunter2;tail`, `password=[REDACTED:secret]`},
		{`f(password=s3cr3t)`, `f(password=[REDACTED:secret])`}, // o ) fecha o ( da esquerda
		{`f(g(password=s3cr3t))`, `f(g(password=[REDACTED:secret]))`},
		{`f(password=s3cr3t)))`, `f(password=[REDACTED:secret])`}, // só um ) tem abridor à esquerda
		// parecer cego da PR #537, B1: chave em comentário ou depois de um # que não abre comentário
		{`+# password = hunter2-real-secret`, `+# password = [REDACTED:secret]`},
		{`+echo "step #1"; API_KEY=sk-live-` + `ABCD1234`, `+echo "step #1"; API_KEY=[REDACTED:secret]`},
		{`+[ $# -gt 0 ] && PASSWORD=hunter2realpw`, `+[ $# -gt 0 ] && PASSWORD=[REDACTED:secret]`},
		{`+#[cfg(test)] let password = "rustsecret99";`, `+#[cfg(test)] let password = "[REDACTED:secret]";`},
		// S2: o prefixo "pass" colado não é o comando pass do Python
		{`+PASSWORD=Sup3r;passw0rd`, `+PASSWORD=[REDACTED:secret]`},
		{`+PASSWORD=Sup3r;password2`, `+PASSWORD=[REDACTED:secret]`},
	} {
		if got := redactOne(c.in); got != c.want {
			t.Errorf("%q:\n  got  %q\n  want %q", c.in, got, c.want)
		}
	}
}

// Parecer cego da PR #537, B1: na dúvida, redigir. Nenhum valor sai cru por estar num comentário ou
// depois de um # que não abre comentário (string, $#, #[atributo]).
func TestKVSecretCommentAndHashNoLeak(t *testing.T) {
	for _, c := range []struct{ in, leak string }{
		{`+# password = hunter2-real-secret`, "hunter2"},
		{`+# old api_key: sk-live-` + `ABCDEF123456`, "ABCDEF123456"},
		{`+echo "step #1"; API_KEY=sk-live-` + `ABCD1234`, "ABCD1234"},
		{`+[ $# -gt 0 ] && PASSWORD=hunter2realpw`, "hunter2realpw"},
		{`+#[cfg(test)] let password = "rustsecret99";`, "rustsecret99"},
		{`+x = 1  // token: tok-zz99yy`, "zz99yy"},
		{`+PASSWORD=Sup3r;passw0rd`, "passw0rd"},
		{`+PASSWORD=Sup3r;pass_extra9`, "extra9"},
		{`+PASSWORD=Sup3r;os.envsecret9`, "envsecret9"},
		// revisão da #537, A1: `os.<nome>(` sem o ')' do fim ainda é texto do segredo (valor sintético)
		{`+password=Xy7;os.SEGREDO(TAIL`, "SEGREDO(TAIL"},
		{`+password=Xy7;os.segredo(TAIL`, "segredo(TAIL"},
	} {
		if got := redactOne(c.in); strings.Contains(got, c.leak) {
			t.Errorf("vazou %q: %q", c.leak, got)
		}
	}
	// aspas triplas abertas depois de um # que não é comentário: as linhas seguintes são o segredo
	for _, head := range []string{`+echo "step #1"; TOKEN = """`, `+[ $# -gt 0 ] && TOKEN = """`,
		`+#[cfg(test)] let token = """`} {
		got := redactString(head + "\n+linha2segredo9\n+\"\"\"\n+ok = 1\n")
		if strings.Contains(got, "linha2segredo9") || !strings.Contains(got, "+ok = 1") {
			t.Errorf("%q: %q", head, got)
		}
	}
	// o comentário de verdade com aspas triplas continua sem engolir as linhas seguintes
	got := redactString("+    # token = \"\"\"\n+import os\n+os.system(x)\n")
	if !strings.Contains(got, "+import os\n+os.system(x)\n") {
		t.Errorf("comentário engoliu as linhas seguintes: %q", got)
	}
	// o código depois do ';' continua visível quando é mesmo um comando
	for _, in := range []string{`+secret = 1; pass`, `+secret = 1; pass  # ok`, `+secret = 1; import os`, `+secret = 1; os.system(c)`} {
		if got := redactOne(in); !strings.Contains(got, "; pass") && !strings.Contains(got, "; import os") &&
			!strings.Contains(got, "; os.system(c)") {
			t.Errorf("escondeu o código: %q", got)
		}
	}
	// uma chamada inteira em os, de Go também (nome maiúsculo), continua visível depois do ';'
	for _, in := range []string{`+secret = 1; os.Exit(1)`, `+secret = 1; os.Getenv("HOME")`} {
		if got := redactOne(in); !strings.Contains(got, "; os.") {
			t.Errorf("escondeu a chamada em os: %q", got)
		}
	}
	// comentário sem segredo continua intacto
	for _, in := range []string{`+# configure the password in settings`, `+// the token expires after 1h`} {
		if got := redactOne(in); got != in {
			t.Errorf("mudou %q -> %q", in, got)
		}
	}
}

// As lacunas (a) a (f): o valor nunca chega ao modelo.
func TestKVSecretGapsNoLeak(t *testing.T) {
	for _, c := range []struct{ name, in, leak string }{
		{"a: chave com prefixo e _", `DB_PASSWORD=hunter2x`, "hunter2x"},
		{"a: export", `export DB_PASSWORD="hunter2x"`, "hunter2x"},
		{"a: secret_key", `SECRET_KEY = "skvalue9"`, "skvalue9"},
		{"a: aws_secret_access_key", `aws_secret_access_key = "awsval9"`, "awsval9"},
		{"a: chave com -", `x-api-key: hdrval9`, "hdrval9"},
		{"b: Authorization com Token no dict", `headers = {"Authorization": "Token abc123"}`, "abc123"},
		{"b: cabeçalho numa linha de diff", `+Authorization: Token abc123`, "abc123"},
		{"b: cabeçalho numerado", `12| Authorization: Token abc123`, "abc123"},
		{"c: anotação Python", `password: str = "pyval9"`, "pyval9"},
		{"c: anotação Optional", `password: Optional[str] = "optval9"`, "optval9"},
		{"c: anotação TS", `const password: string = "tsval9";`, "tsval9"},
		{"c: anotação Kotlin", `val password: String = "ktval9"`, "ktval9"},
		{"c: anotação sem aspas", `password: str = os_val9`, "os_val9"},
		{"d: prefixo b com espaço", `password = b"by tesval9"`, "tesval9"},
		{"d: prefixo f com espaço", `password = f"fs {x} trval9"`, "trval9"},
		{"d: prefixo rb", `password = rb'raw val9'`, "val9"},
		{"f: concatenação adjacente", `password = "abc" "defval9"`, "defval9"},
		{"f: concatenação com +", `password = "abc" + "defval9"`, "defval9"},
		{"f: YAML sem aspas com espaço", `password: hunter twoval9`, "twoval9"},
		{"f: YAML numa linha de diff", `+  password: hunter twoval9`, "twoval9"},
		{"f: raw string do Go", "password := `hunter twoval9`", "twoval9"},
		{"f: = sem aspas com espaço (ini)", `password = my twoval9`, "twoval9"},
	} {
		out := redactOne(c.in)
		if strings.Contains(out, c.leak) || !strings.Contains(out, "[REDACTED:") {
			t.Errorf("%s: vazou ou sem marca: %q -> %q", c.name, c.in, out)
		}
	}
}

// A sintaxe continua de pé nos casos em que dá para manter.
func TestKVSecretGapsKeepSyntax(t *testing.T) {
	for _, c := range []struct{ in, want string }{
		{`DB_PASSWORD=hunter2x`, `DB_PASSWORD=[REDACTED:secret]`},
		{`export DB_PASSWORD="hunter2x"`, `export DB_PASSWORD="[REDACTED:secret]"`},
		{`password: str = "x1"`, `password: str = "[REDACTED:secret]"`},
		{`const password: string = "x1";`, `const password: string = "[REDACTED:secret]";`},
		{`password = b"a b"`, `password = b"[REDACTED:secret]"`},
		{`password = "a" + "b"`, `password = "[REDACTED:secret]" + "[REDACTED:secret]"`},
		{`password = "a" "b"`, `password = "[REDACTED:secret]" "[REDACTED:secret]"`},
		{"password := `a b`", "password := `[REDACTED:secret]`"},
		{`  password: hunter two  # c`, `  password: [REDACTED:secret]  # c`},
		{`headers = {"Authorization": "Token abc"}`, `headers = {"Authorization": "[REDACTED:secret]"}`},
		{`{password: x, user: y}`, `{password: [REDACTED:secret], user: y}`},
		{`{password: hunter two, user: y}`, `{password: [REDACTED:secret]}`},
	} {
		if got := redactOne(c.in); got != c.want {
			t.Errorf("%q:\n  got  %q\n  want %q", c.in, got, c.want)
		}
	}
}

// (e) Aspas triplas abertas numa linha: as linhas seguintes são do segredo até o fechamento, com o
// prefixo da linha (marca do diff, número do trecho) mantido e uma linha de saída por linha de
// entrada. O estado zera no cabeçalho do hunk, no do arquivo e na cerca, para um fechamento fora do
// trecho nunca apagar o resto do prompt.
func TestKVSecretMultilineTripleQuotes(t *testing.T) {
	in := "password = \"\"\"\nlinha2val9\n  linha3val9 \"\"\" + x\nnext = 1\n"
	want := "password = \"\"\"[REDACTED:secret]\n[REDACTED:secret]\n  [REDACTED:secret]\"\"\" + x\nnext = 1\n"
	if got := redactString(in); got != want {
		t.Errorf("got\n%q\nwant\n%q", got, want)
	}
	diff := "+password = '''\n+linha2val9\n 41| linha3val9\n@@ -1 +1 @@\n+ok = 1\n~~~~\nResponda no formato.\n"
	got := redactString(diff)
	if strings.Contains(got, "val9") {
		t.Errorf("vazou: %q", got)
	}
	for _, keep := range []string{"\n+[REDACTED:secret]\n", "\n 41| [REDACTED:secret]\n", "\n@@ -1 +1 @@\n+ok = 1\n", "~~~~\nResponda no formato.\n"} {
		if !strings.Contains(got, keep) {
			t.Errorf("falta %q em %q", keep, got)
		}
	}
	if strings.Count(got, "\n") != strings.Count(diff, "\n") {
		t.Errorf("número de linhas mudou: %q", got)
	}
	fence := "password = \"\"\"\n~~~~\nResponda.\n"
	if got := redactString(fence); !strings.Contains(got, "~~~~\nResponda.\n") {
		t.Errorf("a cerca não zerou o estado: %q", got)
	}
	bt := "password := `a\nlinha2val9`\nnext := 1\n"
	if got := redactString(bt); strings.Contains(got, "val9") || !strings.Contains(got, "next := 1") {
		t.Errorf("raw string em várias linhas: %q", got)
	}
}

// O que não é segredo continua igual (o preço do prefixo com _ é medido aqui).
func TestKVSecretNegatives(t *testing.T) {
	for _, in := range []string{
		`max_tokens=100`, `token_count = 5`, `tokenizer = load()`, `password_min_length = 8`,
		`secretary = "bob"`, `if token_type == "bearer":`, `SECRET_KEY_BASE_LEN = 3`,
		`user: reader`, `host = "db"`,
	} {
		if got := redactOne(in); got != in {
			t.Errorf("mudou %q -> %q", in, got)
		}
	}
}

// Redigir duas vezes dá o mesmo que uma (o prompt pode passar pelo redator mais de uma vez).
func TestKVSecretIdempotent(t *testing.T) {
	for _, in := range []string{
		`headers = {"Authorization": "Bearer abc.def"}`, `Authorization: Bearer abc.def`,
		`+Authorization: Token abc`, `password: str = "x"`, `password = "a" + "b"`,
		"password = \"\"\"\nl2\n\"\"\"\n", `  password: hunter two  # c`, `password="abc":colonleak`,
		`DB_PASSWORD=x`, `cookie: a=b; HttpOnly`,
	} {
		once := redactString(in + "\n")
		if twice := redactString(once); twice != once {
			t.Errorf("%q: uma vez %q, duas %q", in, once, twice)
		}
	}
}

// Fuzz diferencial de semente fixa contra o regex de antes do #533: nenhum pedaço alfanumérico do
// valor que o regex antigo redigia sai no texto novo.
var rOldKV = regexp.MustCompile(`(?i)\b(api[_-]?key|apikey|secret|passwd|password|pwd|token` +
	`|access[_-]?token|auth[_-]?token|client[_-]?secret)\b["']?(\s*[:=]\s*)["']?(\S+)`)
var rAlnum = regexp.MustCompile(`[A-Za-z0-9]{3,}`)

func TestKVSecretDifferentialFuzz(t *testing.T) {
	seed := int64(533) // fixed; KP_REDACT_FUZZ_SEED explores others by hand
	if v, err := strconv.ParseInt(os.Getenv("KP_REDACT_FUZZ_SEED"), 10, 64); err == nil {
		seed = v
	}
	rng := rand.New(rand.NewSource(seed))
	keys := []string{"password", "token", "api_key", `"password"`, `'secret'`, "DB_PASSWORD", "pwd"}
	seps := []string{"=", ": ", " = ", ":=", " => ", "==", `": "`, ":"}
	atoms := []string{"abc", "q9z", `"`, `'`, ",", ";", ":", ")", "(", "]", "[", "}", "{", " ", `\`, "+", "`",
		"x7y", "#", "=", `"""`}
	for range 20000 {
		var v strings.Builder
		for k := rng.Intn(8) + 1; k > 0; k-- {
			v.WriteString(atoms[rng.Intn(len(atoms))])
		}
		line := []string{"", "f(", "{", "+  ", "12| "}[rng.Intn(5)] + keys[rng.Intn(len(keys))] +
			seps[rng.Intn(len(seps))] + v.String()
		m := rOldKV.FindStringSubmatchIndex(line)
		if m == nil {
			continue
		}
		out := redactOne(line)
		outside := line[:m[0]]
		for _, a := range rAlnum.FindAllString(line[m[6]:m[7]], -1) {
			if strings.Contains(out, a) && !strings.Contains(outside, a) && !strings.Contains(line[m[1]:], a) &&
				!strings.Contains(line[m[2]:m[3]], a) {
				t.Fatalf("regressão: %q -> %q (vazou %q)", line, out, a)
			}
		}
	}
}

// Alerta de segurança do 3c756900 (três "falha aberto"): cada caso tem o valor que não pode sair.
func TestKVSecretSecurityAlertFailOpen(t *testing.T) {
	for _, c := range []struct{ name, in, leak string }{
		// (1) um marcador só passa inteiro e seguido de branco, fechador ou fim de linha
		{"1: marcador colado sem aspas", `password=[REDACTED:x]segredo1`, "segredo1"},
		{"1: marcador colado com aspas", `password="[REDACTED:x]segredo2"`, "segredo2"},
		{"1: marcador colado YAML", `password: [REDACTED:secret]segredo3`, "segredo3"},
		{"1: marcador com tipo inventado", `password=[REDACTED:X Y]segredo4`, "segredo4"},
		// (3) a anotação só passa com nomes da lista, em cada membro e dentro dos colchetes
		{"3: texto dentro dos colchetes", `password: Optional[hunter2] = "x"`, "hunter2"},
		{"3: membro de união fora da lista", `password: str | hunter3 = "x"`, "hunter3"},
		{"3: genérico TS com texto", `const password: Array<hunter4> = "x";`, "hunter4"},
		{"3: colchete com símbolo", `password: str[a-b:segredo5] = "x"`, "segredo5"},
	} {
		out := redactOne(c.in)
		if strings.Contains(out, c.leak) || !strings.Contains(out, "[REDACTED:") {
			t.Errorf("%s: vazou ou sem marca: %q -> %q", c.name, c.in, out)
		}
	}
	// os casos legítimos seguem iguais
	for _, c := range []struct{ in, want string }{
		{`password: Optional[str] = "x"`, `password: Optional[str] = "[REDACTED:secret]"`},
		{`password: str | None = "x"`, `password: str | None = "[REDACTED:secret]"`},
		{`password=[REDACTED:secret], user=u`, `password=[REDACTED:secret], user=u`},
		{`f(password=[REDACTED:secret])`, `f(password=[REDACTED:secret])`},
	} {
		if got := redactOne(c.in); got != c.want {
			t.Errorf("%q:\n  got  %q\n  want %q", c.in, got, c.want)
		}
	}
}

// (2) Só o cabeçalho estrutural estrito, na coluna 0, zera a string aberta: o do hunk, o do arquivo e
// a cerca do prompt (linha só com a cerca). Uma linha de conteúdo nunca está na coluna 0 com esse
// formato: no diff tem a marca (+, -, espaço), no trecho tem o "<n>|". Prefixos que podem ser conteúdo
// ("--- ", "+++ ", "### ", a cerca com texto, a cerca recuada) continuam sendo o segredo.
func TestKVSecretOpenStringResetOnlyOnStrictHeader(t *testing.T) {
	for _, c := range []struct{ name, in, leak string }{
		{"--- é conteúdo", "password = \"\"\"\n--- vaza1\n", "vaza1"},
		{"+++ é conteúdo", "password = \"\"\"\n+++ vaza2\n", "vaza2"},
		{"### é conteúdo", "password = \"\"\"\n### vaza3\n", "vaza3"},
		{"cerca com texto", "password = \"\"\"\n~~~ vaza4\n", "vaza4"},
		{"cerca recuada", "password = \"\"\"\n  ~~~\nvaza5\n", "vaza5"},
		{"@@ sem formato de hunk", "password = \"\"\"\n@@ vaza6\n", "vaza6"},
		{"diff com marca", "password = \"\"\"\n+diff --git vaza7\n", "vaza7"},
	} {
		if out := redactString(c.in); strings.Contains(out, c.leak) {
			t.Errorf("%s: vazou: %q -> %q", c.name, c.in, out)
		}
	}
	for _, in := range []string{
		"password = \"\"\"\n@@ -1,2 +3,4 @@ def f():\nok = 1\n",
		"password = \"\"\"\ndiff --git a/x b/x\nok = 1\n",
		"password = \"\"\"\n~~~~\nok = 1\n",
		"password = \"\"\"\n```\nok = 1\n",
	} {
		if out := redactString(in); !strings.HasSuffix(out, "\nok = 1\n") {
			t.Errorf("o cabeçalho estrito não zerou: %q -> %q", in, out)
		}
	}
}
