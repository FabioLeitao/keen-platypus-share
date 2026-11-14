# Pinned template catalog for `kp-template-scan`

YAML here is **executable** scanner input. Only operator-reviewed files belong
in this directory. The wrapper **never** runs `-update-templates` and **fails**
if this tree has no `*.yaml`/`*.yml` files (it will not download from GitHub).
`kp-template-scan` also **parses** each file and rejects executable constructs
(`code`, `javascript`, `headless`, `exec`, …) — see `go/kp-template-scan/template_format.go`
and [ASSURANCE_CASE.md](../../docs/ASSURANCE_CASE.md).

Override the directory with `--templates` or `KP_TEMPLATE_SCAN_TEMPLATES`.
