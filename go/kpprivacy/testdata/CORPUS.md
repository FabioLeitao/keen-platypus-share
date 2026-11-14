# kpprivacy test corpus (#235)

All literals in this tree are **generated synthetic** values for privacy-adapter tests.
They are designed to look plausible to PII detectors but are not real people or credentials.

| File | Role |
| --- | --- |
| `kp235_probe.csv` | Plausible-real appearance (email + CPF-shaped field); pairs with `l1/kp235_probe.manifest.json`. |
| `l1/kp235_probe.manifest.json` | Golden L1 export (metadata only); see `l1/PROBE.md` for regeneration. |

## `.kp-synthetic-data` policy

At the **scanned repository root**, a JSON array of repo-relative slash paths (no wildcards)
declares paths whose Boar hits are **reviewed synthetic** by the operator:

```json
["testdata/kp235_probe.csv", "fixtures/synthetic/demo.csv"]
```

The privacy adapter loads this file via `ManifestSource` (working tree or trusted git ref).
Matching findings keep `candidate_state: suspected` on the receipt but use `rule_id` suffix
`.synthetic` (`boar/<pattern>.synthetic`, `tool` `data-boar`). `kpreceipt.ActiveFindings()` excludes
only those privacy findings so declared-synthetic hits do not drive `findings` verdict or gate failure
(#235, #271).

Malformed or over-broad manifests fail the adapter run (`coverage: failed`) with an explicit error.
