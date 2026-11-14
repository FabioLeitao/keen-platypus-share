# kp-config-guard

Deterministic detector for **trust model B** in code-security reviews (issue #271): scanner
configuration, ignore lists, KP policy files under `.kp/code-security/`, and the `.kp-synthetic-data`
manifest are trustworthy only when they come from the **merge base**, not from the PR head. This tool
does not apply head-side changes to those paths; it reports them as findings so the review pipeline
can surface silencing attempts explicitly.

See [Trust model B — repo config from the base](USAGE.md#trust-model-b--repo-config-from-the-base-271)
for the product concept.

## What it detects

1. **Catalog file changes** — Any path in the built-in scanner-config catalog (for example
   `.gitleaks.toml`, `.semgrepignore`, `trivy.yaml`, `.kp-synthetic-data`, and every file under
   `.kp/code-security/`) that appears in the base..head changed-file list, including deletions.
   Hierarchical names (`pyproject.toml`, `ruff.toml`, `.shellcheckrc`, `osv-scanner.toml`, and
   their dotted variants) match at **any** directory depth, so a nested `pyproject.toml` also
   raises the warning.
   Rule ids: `kp/scanner-config-changed` (third-party scanner config) and `kp/kp-config-changed`
   (under `.kp/code-security/`).

2. **Suppression markers on added lines** — Inline markers on **added** diff lines only (not context or
   removed lines), such as `nosemgrep`, `# nosec` / `#nosec`, `# noqa`, `gitleaks:allow`, `//nolint`,
   `# shellcheck disable`, `# hadolint ignore`, `NOSONAR`, `# pragma: allowlist secret`, and `// #nosec`.
   Rule id: `kp/suppression-marker-added`. Messages name the marker only; they never echo the full
   source line.

## CLI

```bash
kp-config-guard --diff-json diff.json --out findings-fragment.json
```

Input JSON extends `kp-diff-prep` output with an `added_lines` array:

```json
{
  "base_sha": "<40-char>",
  "head_sha": "<40-char>",
  "changed_files": [{"status": "modified", "filename": "path"}],
  "added_lines": [{"path": "file.go", "line": 10, "text": "..."}]
}
```

Exit **0** when analysis completes (findings may be non-empty). Exit **2** on usage or I/O errors.
Exit **4** when `changed_files` or `added_lines` is absent. An empty array is complete.

## Limits

- Detects **that** a catalog path changed or **that** a known marker was added; it does **not** judge
  whether a suppression is justified.
- Unknown suppression syntax is not detected.
- `kp-code-security run` with a base ref, and the phased base receipt, call this detector with both
  lists (#429). A git failure is an error. The receipt records that the guard ran and the file and
  line counts. #236 stays the agnostic delivery surface (Markdown, SARIF, generic hook, CI template).
