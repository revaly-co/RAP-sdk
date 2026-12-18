# SC-1078 — Re-pin to spec v2.25.0 with model text-form redaction

**Branch:** `features/SC-1078-repin-spec-v2.25.0` · **Started:** 2026-12-18 · **Decides nothing new:**
implements the ADR-SDK-020 amendment of 2026-12-10 (OQ-20), accepted 2026-12-12 by the review and
merge of PR #136, whose decision 6 requires the re-pin, the regeneration, the redaction and its
tests in one pull request.

## Plan status

| Phase | Status | Evidence |
| --- | --- | --- |
| Re-pin `spec/pin.yaml`, `.sha256`, `provenance.json` to `spec/v2.25.0+cb8b7d1` | Done | `spec/README.md` verify recipe: all four commands pass, pin sha matches |
| Regenerate the six cores | Done | only `PaymentMethodResponse`, `RefundRequest`, `RtnDataAdditionalTransactionData` and `RtnDataPartnerRiskData` change beyond the version lines; no file added or removed; `go.mod` unchanged |
| Redaction mechanisms (decision 4) | Done | `.NET`, Java, Go and Python `repr` steps in `pipeline/generate.sh`; PHP, Python `to_str()` and TypeScript template fork edits; one list, `CARD_FIELDS`, checked against each fork |
| Decision-7 tests ×6 | Done | .NET 98, Java 116, PHP 147, Python 252, TypeScript 148, Go 75 pass, each with a negative control (redaction removed: text-form tests fail, JSON and log-capture tests pass) |
| Records | Done | ADR-SDK-020 and ADR-SDK-023 status and step table, `runtime-tdd.md` §6, configs, READMEs, open-items OQ-20, watchdog checklist, status snapshot |
| Local stage 1–3, fresh-context review | Done | two full regenerations byte-identical (863 core files); all six suites green on the final tree from local runs (Java and PHP in containers, spotless on an LF copy); review REQUEST_CHANGES with three findings, all fixed in the second commit |

## Decisions made during implementation

- **Pin v2.25.0, not v2.23.0.** The amendment named v2.23.0+01505ac; by 2026-12-18 v2.24.0
  (EI-293, `RefundRequest.gatewayFields`) and v2.25.0 (SC-1169, prose: the card vault as the
  second source of `replacementCardNumber`) had published. Neither adds a card field, so the list
  in decision 3 is unchanged.
- **One list.** `CARD_FIELDS` in `pipeline/generate.sh` drives the .NET, Java and Python steps;
  the PHP, Python and TypeScript forks carry a copy that generation checks.
- **Go `String()` formats with `%+v`.** `fmt` calls `String()` for `%v` and `%+v` alike, so `%v` of
  the two models now shows field names; `GoString()` keeps the model's own type name.
- **PHP `__debugInfo()`** returns the container entries directly, so `var_dump` shows them without
  the protected-property wrapper.

## Review (fresh-context Code Reviewer, 2026-12-18): REQUEST_CHANGES, three findings, all fixed

1. The Go step did not check the type of the other listed fields: it now fails generation unless
   each is `*string`, `NullableString` or one of the two redacted plain strings (negative-tested
   on a copy with `FullPan` made a plain string).
2. Tests missed `PaymentMethodWriteResponse` and `TransactionListPaymentMethod` (.NET, Go, PHP)
   and `RtnDataAdditionalTransactionData` (Go): added.
3. Python's union wrappers printed card fields in their own `to_str()`: decision 4 covers them,
   so the oneOf fork and a step on the stock anyOf wrappers now scrub them.

## Known issues

- **OQ-21:** a pattern-breaking `replacementCardNumber` fails an approved charge as outcome
  unknown in Python and PHP; Python chains a `ValidationError` that quotes the value. Owner
  decision; unlikely given the platform's own pattern.
