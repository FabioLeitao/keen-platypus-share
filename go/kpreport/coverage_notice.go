package kpreport

import (
	"strings"

	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

// coverageNotice explains a declared coverage row in English and pt-BR. ok is false for
// adapter rows, whose coverage state already speaks for itself.
func coverageNotice(tool kpreceipt.ToolRecord) (en, pt string, ok bool) {
	switch {
	case tool.CoverageReason == "":
		return "", "", false
	case tool.Name == kpreceipt.ToolBaseImageEOL && tool.Coverage == kpreceipt.CoverageNotRun:
		return "A Dockerfile base image is past end of life. Advisory data for it may be incomplete, so few or no findings do not mean it is safe.",
			"Uma imagem base de Dockerfile está fora de suporte (EOL). Os dados de vulnerabilidade dela podem estar incompletos: poucos achados, ou nenhum, não significam que ela é segura.", true
	case tool.Name == kpreceipt.ToolBaseImageEOL:
		return "The support status of the base images could not be fully judged.",
			"Não foi possível avaliar por completo o suporte das imagens base.", true
	case tool.Name == kpreceipt.ToolLanguageCoverage:
		return "Source files in these languages were seen, but the inventory emits no signal for them and plans no language-specific adapter.",
			"Há arquivos-fonte nestas linguagens, mas o inventário não emite sinal para elas nem planeja adaptador específico.", true
	}
	return "", "", false
}

func coverageNoticeSection(receipt *kpreceipt.RunReceipt) string {
	var b strings.Builder
	for _, tool := range receipt.Tools {
		en, pt, ok := coverageNotice(tool)
		if !ok {
			continue
		}
		if b.Len() == 0 {
			b.WriteString("## Coverage notices\n\n")
		}
		b.WriteString("- " + mdCell(tool.Name) + ": " + mdCell(tool.CoverageReason) + "\n")
		b.WriteString("  - " + en + "\n")
		b.WriteString("  - pt-BR: " + pt + "\n")
	}
	if b.Len() > 0 {
		b.WriteString("\n")
	}
	return b.String()
}

// coverageNoticeText is the same notice as one plain-text SARIF message, or "".
func coverageNoticeText(tool kpreceipt.ToolRecord) string {
	en, pt, ok := coverageNotice(tool)
	if !ok {
		return ""
	}
	return tool.CoverageReason + ". " + en + " pt-BR: " + pt
}
