# Exit codes

Used by `apply.sh`, `google/gctl.sh` and `google/job.sh`. Defined in `common.sh` (`HG_E_*`).

| Code | Name | Meaning |
|---|---|---|
| 0 | OK | Done. |
| 1 | FAIL | The operation failed. The message says why. |
| 2 | USAGE | Unknown action, bad argument or unsafe name. Nothing was run. |
| 3 | MANIFEST | A manifest or profile is missing, not valid JSON or has an unsupported schema. |
| 4 | CORE | Refused: a core package is removed by switching the profile to None. |
| 5 | NEEDED | Refused: another deployed package needs it. |
| 6 | BUSY | Another job is running. Wait or cancel it. |
| 7 | ENV | The environment is not supported (Android older than 14, no root manager). |
| 8 | PARTIAL | `apply.sh` finished, but some single steps were skipped or failed (for example a state that could not be read). The log has the details. The WebUI shows a warning, not an error. |
| 130 | CANCELLED | A download was cancelled. |

Dry runs (`apply.sh --dry-run`, `gctl.sh plan`) never use code 8: they change nothing.
