# ADR-SDK-020 — PCI Scope: Merchant-Side; SDK Obligation Is Values-Free Logging

**Status:** Accepted — decided 2026-07-10 (OQ-13, Charles): the RFC approval explicitly covers the scope determination and the logging obligation; QSA/policy link is a tracked follow-up
**Amendment:** accepted 2026-12-12 (SC-1078, OQ-20; the merge of PR #136 after review) and
implemented 2026-12-18 with the re-pin to spec v2.25.0+cb8b7d1: the generated models' text forms
print `[scrubbed]` for card numbers and verification values in every SDK language. See
[Amendment](#amendment--2026-12-10-sc-1078-model-text-forms-redact-card-fields) below.
**Source:** RFC-046 §9 / §11 OQ-13 / §12 approval notes · inline review thread (PCI authority, 2026-07-08)
**Owner:** Leadership + Compliance (authority); SC Eng (obligations)

## Context

The SDK assembles payment payloads: **PAN/CVV pass through it in memory, merchant-side.** Review
flagged that "merchant's PCI scope" is a compliance determination stated as fact and required a
named authority: either a linked compliance policy / QSA assessment, or the leadership approval
explicitly covering the determination.

## Problem

Establish, with an accountable authority, where PCI DSS scope sits for six public packages that
handle cardholder data inside merchant payment systems — and what obligations the SDK carries
regardless.

## Decision

1. **Scope determination:** the SDK executes inside merchant infrastructure; PAN/CVV handled in
   memory there is the **merchant's PCI scope**. RAP-core's scope is unchanged by the SDK's
   existence (the API contract is unchanged).
2. **Authority:** per the §12 approval note, the 2026-07-10 approval (Charles) **explicitly covers
   this scope determination together with the values-free logging obligation**. Linking the QSA
   assessment / compliance policy when available remains a tracked follow-up
   (`../open-items.md`).
3. **SDK obligations (binding, all languages):**
   - **default logging is values-free** — no payload values at default verbosity, ever;
   - debug-level logging **scrubs PAN/CVV/PII**;
   - **mock mode uses only synthetic data** (never recorded live payloads);
   - merchant API keys are redacted from all logs and exception messages (trust boundary,
     ADR-SDK-004).

## Rationale

- The trust boundary already places execution, credentials, and routing merchant-side; scope
  follows execution. What the SDK *can* control — and therefore must — is that it never becomes an
  accidental cardholder-data sink via logs, traces, or test fixtures.
- An explicit approver statement was the review's named alternative to a policy link; it makes the
  determination owned rather than assumed.

## Alternatives considered

- **Block approval on the QSA/policy link:** rejected by the approver — the explicit approval
  statement covers it; the link remains a follow-up so the paper trail completes.
- **Treat the SDK as in-scope vendor software (PA-DSS-style validation):** not applicable to a
  merchant-embedded open-source library; obligations are carried as engineering controls instead.

## Consequences

- The values-free default is a **DX-contract commitment** (§c) and a GA checklist item per
  language — verified, not assumed: tests assert that default-level logs of full request/response
  cycles contain no payload values.
- The wire-trace hook (DX contract §c) emits **scrubbed** payloads only; scrubbing lives in the
  runtime, not in the hook consumer.
- Issue templates (ADR-SDK-012) instruct merchants never to attach PAN/CVV/keys; values-free logs
  make compliant bug reports the default output.
- If the QSA assessment, once linked, narrows or adjusts the determination, this ADR is amended —
  the obligations above are a floor either way.

## Implementation guidance

- Centralize scrubbing per language runtime (single scrub function applied to logs, exceptions,
  wire traces, and mock recordings); test it against the full payload schema, not a field list
  that can drift.
- Scrub by **allowlist** (emit only known-safe fields) rather than denylist where feasible —
  schema evolution then fails safe.
- CI includes a log-capture test per language: run a charge + failure + reconcile against the mock
  transport at default and debug levels; assert no PAN/CVV/key material in output.

## Amendment — 2026-12-10 (SC-1078): model text forms redact card fields

**Status:** Accepted — drafted 2026-12-10 for ratification by Dimitri Pankov as RAP SDK author
(SC-1078, tracked as OQ-20); the review of the pull request that carries it is the decision, and
that pull request (#136) was approved and merged on 2026-12-12. Implemented 2026-12-18 (see
[As executed](#as-executed--2026-12-18) at the end). It adds to the obligations in decision 3,
which SC Eng owns (Owner line above); the scope determination and its authority (decisions 1 and
2) are untouched. No failover-contract change.

### Context

- Platform spec v2.22.0+27181a3 (2026-12-08), and v2.23.0+01505ac after it, add
  `replacementCardNumber` to `PaymentMethodResponse`: the full number of a replacement card that
  Worldpay's real-time account updater reported, as 13 to 25 digits (`^[0-9]{13,25}$`). It is
  returned once, on the charge or authorize response, so that the merchant can update the card it
  keeps on file; the platform never returns it again. The SDKs pin v2.21.0+66e302b, and the
  re-pin issue (#135) asks for v2.23.0.
- Decision 3 covers what the SDK writes: logs, exception messages, wire traces and mock
  recordings. Each runtime meets it through one allowlist scrubber (`RapScrubber` in .NET, Java,
  PHP and TypeScript, `_scrub.py` in Python, `scrub.go` in Go), which prints every value outside
  its allowlist (16 field names; 15 in .NET, which has no `state`) as `[scrubbed]`.
  `replacementCardNumber` is not on the allowlist, so the SDK's own logs and the wire-trace hook
  already hide it without a code change.
- Decision 3 does not cover the text form of a generated model: the string a language produces
  when the caller prints, logs or inspects the model object itself. On the v2.21.0 cores (read
  from the generated code on 2026-12-10):

  | Core | Text form | What it prints |
  | --- | --- | --- |
  | .NET | `ToString()` | Every property, verbatim; a parent calls each nested model's `ToString()` |
  | Java | `toString()` | Every field, verbatim; a parent calls each nested model's `toString()` |
  | PHP | `__toString()`, a pretty-printed `json_encode` of the whole object tree; `var_dump` and `print_r` show the protected `$container` | Every value, verbatim, at every depth |
  | Python | pydantic `repr()` and `str()`; the generated `to_str()`, a `pprint` of `model_dump()` for the whole tree | Every field, verbatim |
  | TypeScript | Models are interfaces over plain objects; `console.log` and `util.inspect` print the object | Every property, verbatim |
  | Go | `%v`, `%+v` and `%#v` on the struct | A plain `string` field verbatim; an optional field (`*string` or `NullableString`) as a pointer address, never the value |

- So a caller who logs a model object writes its card fields into the caller's own logs, outside
  the SDK's scrubber. That is already true of the card number and verification value a caller
  sends; after the re-pin it would also be true of a full card number the platform returns. The
  card fields in the v2.23.0 spec:

  | Schema | Field | Value | Direction |
  | --- | --- | --- | --- |
  | `CreditCard` | `number` | Full card number | Request |
  | `CreditCard` | `cardVerificationCode` | Card verification value | Request |
  | `PaymentMethodRecacheRequestPaymentMethodCreditCard` | `verificationValue` | Card verification value | Request |
  | `RtnDataAdditionalTransactionData` | `fullPan` | Full card number, forwarded to RTN | Request |
  | `PaymentMethodResponse` | `replacementCardNumber` | Full replacement card number (from v2.22.0) | Response |
  | `PaymentMethodResponse`, `PaymentMethodWriteResponse` | `creditCardNumber`, `cvv` | Masked card number and masked verification value, per the spec | Response |
  | `TransactionListPaymentMethod` | `creditCardNumber` | Masked card number ("the full number is never returned") | Response |

- Repository rule 1 (`languages/*/core/` changes only by regeneration) leaves the generator as
  the only way to change a text form. The ADR-SDK-023 amendment of 2026-11-27 sets the order: a
  generator flag, then a template override, then a post-generation step where neither can make
  the change, and "a new step is decided in an ADR or an ADR amendment". No generator flag
  redacts a field. A Mustache template cannot select a field by name when it generates, and the
  spec marks none of these fields with an extension a template could test; a template can only
  emit code that compares names at run time, in every model it renders. The templates that print
  the text forms are already forked for PHP and Python (`model_generic.mustache`) and TypeScript
  (`modelGeneric.mustache`). For .NET and Java they are stock (`modelGeneric.mustache`,
  `pojo.mustache`), and Go's text form is `fmt`'s default, as no Go model defines `String()` or
  `GoString()`; those three languages fork other templates only.

### Decision

1. **Text forms redact the card fields.** In every SDK language, the text form of a generated
   model prints `[scrubbed]` in place of the value of each card field in the table above that
   holds a value, except as decisions 4 (Python `repr()` and `str()`) and 5 (TypeScript requests)
   state. A field that is absent, null or (in Go) empty prints as it does today, so a reader can
   still tell whether it is set; the exception is Python's `repr()` and `str()`, which leave a
   listed field out whether or not it is set (decision 4). `[scrubbed]` is the token the six runtime scrubbers already print. Every
   other field prints as today.
2. **Values and serialization are unchanged.** Getters, properties and attribute access return
   the full values, and every JSON path writes them: System.Text.Json in .NET, Jackson in Java,
   `jsonSerialize()` and `json_encode` in PHP, `model_dump()`, `to_dict()` and `to_json()` in
   Python, `<Model>ToJSON` and `JSON.stringify` in TypeScript, `MarshalJSON` in Go. A merchant
   still reads `replacementCardNumber` in code and stores it. A caller who logs the JSON form
   chooses to write the values, as when it logs the field itself.
3. **The list is the table above**, including the response fields the spec documents as masked:
   the SDK cannot check the masking, and a reader loses nothing, because `lastFourDigits` and
   `firstSixDigits` on the same models keep printing. Where a mechanism matches at run time by
   JSON name (PHP, Python `to_str()`, TypeScript; PHP's `__debugInfo()` first translates its
   container keys, such as `card_verification_code`, through `attributeMap()`), a field with a
   listed name in any other model is redacted too; no other model has one today, and the error
   is on the safe side. A card
   field that a later spec adds joins the list by amending this decision; the follow-up adds
   that question to the re-pin checklist the ADR-SDK-025 watchdog issue carries.
4. **Mechanism, per language.** Where the language already forks the template that prints the
   text form (PHP, Python `to_str()`, TypeScript), the change goes into that fork as a run-time
   name check: the preferred level under ADR-SDK-023, with no new fork. Elsewhere it is a
   post-generation step on the named model files, under the rules of the ADR-SDK-023 amendment:
   it runs in the pinned image, it edits only the named files, and it fails generation when a
   target file or field is missing or when an unredacted text-form line for a listed field
   survives. No new model template is forked.

   **This is an exception to the order in decision 1 of the ADR-SDK-023 amendment, for .NET,
   Java and Go.** A template override could make the change there too, at a larger cost. In .NET
   and Java it means forking the stock model template that prints the text form
   (`modelGeneric.mustache`, `pojo.mustache`), which also emits every model's properties,
   constructors and equality and changes with each generator release. In Go it means forking the
   small `model.mustache` to add `String()` and `GoString()` with a run-time name check, but a
   template cannot pick models by name, so every model would gain both methods and every model's
   `%v`, `%+v` and `%#v` output would change. A step that edits one line per listed field (.NET,
   Java) or two named models (Go) is the smaller standing liability. The comments of these
   three steps cite this amendment as their reason, and their rows in the ADR-SDK-023 step table
   say so. The Python step meets the order as written: a template cannot add `repr=False` to one
   field (the SC-886 reason), and the template-level alternative, overriding pydantic's
   `__repr_args__`, would rely on a pydantic internal.

   | Language | Level | Change |
   | --- | --- | --- |
   | .NET | Step | In the named `Model/*.cs` files, the `ToString()` line of each listed property appends `[scrubbed]` instead of a non-null value. A parent's `ToString()` calls the nested model's, so nested models are covered. |
   | Java | Step | In the named `model/*.java` files, the `toString()` line of each listed field appends `[scrubbed]` only when a value is present and non-null. `creditCardNumber`, `cvv` and `cardVerificationCode` are `JsonNullable<String>`, which is undefined (not null) when the field is absent, so a plain null check would print `[scrubbed]` for an absent field. `toUrlQueryString()` is a serialization form and is not touched. |
   | PHP | Template (the existing `model_generic.mustache` fork) | `__toString()` encodes the sanitized object tree with every listed key that holds a value replaced, at every depth, because a parent encodes its nested models itself. A new `__debugInfo()` returns the container with the same replacement, matching each container key through `attributeMap()`; `var_dump` and `print_r` call it for each nested model. `jsonSerialize()` and `toHeaderValue()` are not touched. |
   | Python | Step, and template (the existing `model_generic.mustache` fork) | The step adds `repr=False`, pydantic's documented switch, to each listed field's `Field(...)` in the named `models/*.py` files, so `repr()`, `str()` and pretty printers leave the field out; a template cannot do it because the generator hands the template each field declaration as one precomputed string (the SC-886 reason). The template makes `to_str()` print the dumped tree with every listed key that holds a value replaced, at every depth. `model_dump()`, `to_dict()` and `to_json()` are not touched. |
   | TypeScript | Template (the existing `modelGeneric.mustache` fork) | `<Model>FromJSONTyped` gives the object it returns a non-enumerable `Symbol.for('nodejs.util.inspect.custom')` method that returns a copy with every listed key that holds a value replaced; `console.log` and `util.inspect` call it at every depth. `JSON.stringify`, `Object.keys`, spread, `Object.assign` and deep-equality assertions ignore a non-enumerable symbol-keyed property, so the object's shape and its JSON do not change, and the registered symbol needs no `node:util` import in the dependency-free core. |
   | Go | Step | Optional fields already print as pointer addresses and need no change. `CreditCard.Number` and `PaymentMethodRecacheRequestPaymentMethodCreditCard.VerificationValue` are plain `string` fields, so the step adds `String()` and `GoString()` to those two models; each prints a method-free copy of the struct with the field replaced when it is not empty. Both methods take value receivers: `PaymentMethodRecacheRequest` holds its payment method, and that holds its card, by value, and `fmt` finds only value-receiver methods on a field held by value, so a pointer receiver would still print the verification value there. `MarshalJSON` is not touched. |

   Python leaves the field out of `repr()` and `str()` instead of printing `[scrubbed]`, because
   pydantic has no documented way to replace a value in its representation.
5. **TypeScript reaches response models only.** TypeScript callers build requests as plain
   object literals typed by the interfaces, and the SDK never creates or deserializes them, so
   nothing can attach to a `CreditCard`, `PaymentMethodRecacheRequestPaymentMethodCreditCard` or
   `RtnDataAdditionalTransactionData` object. The TypeScript guarantee covers the response models
   the SDK builds, and the TypeScript README says so.
6. **It ships with the re-pin.** One pull request carries the re-pin to v2.23.0+01505ac, the
   regeneration of the six cores (Docker is needed for the digest-pinned generator image), the
   steps and template edits, the tests, and the records: the new steps in the ADR-SDK-023 step
   table, the edited forks in each language's `config.yaml`, the rule in `runtime-tdd.md` §6, and
   a status snapshot. No release carries `replacementCardNumber` without the redaction. The
   version follows `pipeline-and-release.md` §4 for the re-pin.
7. **Tests**, per language, with synthetic values only (decision 3):
   - the text form of a model with each listed field set does not contain the value, and
     contains `[scrubbed]` where the language prints the field, for the model on its own and
     nested in a parent where the language prints nested models (a `TransactionResponse`
     carrying a `PaymentMethodResponse`; outside TypeScript, a `PaymentRequest` carrying a
     `CreditCard`; in Go also a `PaymentMethodRecacheRequest`, which holds its card by value),
     for each text form in the tables above: .NET `ToString()`; Java `toString()`; PHP string
     cast, `var_dump` and `print_r`; Python `repr()`, `str()` and `to_str()`; TypeScript
     `util.inspect` and a captured `console.log`; Go `%v`, `%+v` and `%#v`;
   - a listed field that is absent, one explicitly set to null where the model allows it, and in
     Go an empty plain-string field, prints as it does today, not as `[scrubbed]` (Python
     `repr()` and `str()` excepted: they leave the field out, decision 4);
   - the JSON form of the same model still contains every value, and a JSON round trip reads
     back the value that was set;
   - the existing log-capture test gains a response carrying `replacementCardNumber` and asserts
     that the scrubbed payload prints `[scrubbed]`, which already holds: in the debug log and the
     wire trace, and in Go, whose runtime writes payloads only to the wire-trace hook, in the
     wire trace.

   The text-form tests fail against today's cores. The JSON and log-capture tests pass before and
   after, and pin what must not change. They extend each language's existing log-capture and
   model-serialization test files; Go has no model-serialization test file, so its round-trip
   test is a new file under `languages/go/tests/`.

### Alternatives considered

- **Redact only `replacementCardNumber`.** The smallest change. Rejected: the full card number
  and verification value a caller sends already print verbatim, and a rule that hides the
  returned number but not the sent one is neither consistent nor easy to state or test. The
  other fields cost only a longer list in the same changes.
- **Do nothing, because the SDK's logs are already scrubbed.** Decision 3 is met for what the
  SDK writes. Rejected: printing a response object is an ordinary way for a caller to log it, and
  from v2.22.0 that would write a full card number into the merchant's logs, undoing in the
  caller's code what decision 3 does in the SDK. Bug reports (ADR-SDK-012) often carry printed
  objects as well.
- **Text forms print only the scrubber's allowlist**, so a field added later fails safe, as the
  implementation guidance above prefers for logs. Rejected for text forms: the allowlist has 15
  or 16 field names, so almost every model would print `[scrubbed]` throughout and the text form would stop
  serving debugging. The list is kept current at each re-pin instead (decision 3).
- **A spec marker for templates:** the platform marks card fields with an extension, and one
  template override per language redacts every marked field, so a new field is covered at the
  source. Not now: it needs a platform spec change and release first. Worth asking for if more
  card fields appear.
- **Classes or `toString()` overrides for the TypeScript models.** Rejected: `typescript-fetch`
  emits interfaces over plain objects; classes need a generator change (an ADR-SDK-023 revision)
  and break callers who compare or spread plain objects, and `console.log` does not call
  `toString()` on an object.
- **Also redact `dpan` and the 3-D Secure `cryptogram`.** Not proposed: a device account number
  is a wallet token and a cryptogram is single-use; neither is the card number or the
  verification value. The scrubber already hides both in the SDK's logs, and adding one later is
  one more entry in the list.

### Consequences

- A caller who prints a model sees `[scrubbed]` (in Python's `repr()` and `str()`, no entry)
  where a card number or verification value was. Code that parses a text form to read a card
  number stops working; a text form is not a contract.
- The guarantee has edges, which the SDK documentation states: TypeScript covers response models
  only (decision 5); PHP's `var_export()` and `serialize()` do not call `__debugInfo()` and still
  show the container; a caller's own JSON logging writes the values (decision 2).
- The new steps and the edited forks are standing liabilities in the ADR-SDK-023 sense: a
  generator upgrade re-checks them, and a step whose pattern stops matching fails generation
  instead of passing silently.
- **To watch, not decided here: pattern checks on responses in Python and PHP.** The spec gives
  `replacementCardNumber` the pattern `^[0-9]{13,25}$`. The Python core turns a pattern into a
  validator that raises during deserialization, and the PHP setter throws
  `InvalidArgumentException`. If the platform ever returned a value outside the pattern, an
  approved charge would raise in Python and PHP instead of returning, and pydantic's
  `ValidationError` text would include the value (`input_value=...`) unless the model sets
  `hide_input_in_errors`. The platform's own pattern makes this unlikely, and patterned response
  fields such as `expiryMonth`, `lastFourDigits` and `bin` carry the same exposure today. The
  follow-up measures it on the regenerated cores, as PR #129 did for `rtnData`; any change is a
  separate decision.
- No failover classification, error code or reconcile verdict changes.

### As executed — 2026-12-18

Implemented in one pull request with the re-pin (SC-1078), as decision 6 requires.

- **Pin.** `spec/v2.25.0+cb8b7d1`, not v2.23.0+01505ac: v2.24.0 (EI-293) adds the optional
  `RefundRequest.gatewayFields`, and v2.25.0 (SC-1169) describes the card vault's Account Updater
  as a second source of `replacementCardNumber`, prose only. Neither adds a card field, so the
  list in decision 3 is unchanged.
- **One list.** Decision 3's list is `CARD_FIELDS` in `pipeline/generate.sh`. The .NET, Java and
  Python steps derive their files and members from it, and generation fails when the PHP, Python
  or TypeScript fork's copy of the list differs from it.
- **Mechanisms**, as decision 4 states, with these details. .NET prints
  `.Append(X != null ? "[scrubbed]" : null)`. Go's `String()` formats the method-free copy with
  `%+v`, and `fmt` calls `String()` for `%v` and `%+v` alike, so `%v` of the two models now shows
  field names; `GoString()` keeps the model's own type name. PHP's `__debugInfo()` returns the
  container entries directly, so `var_dump` shows them without the protected-property wrapper.
  TypeScript's method is attached by a helper emitted in each model file.
- **Tests**, per decision 7, for every model in the list, with a negative control in every language: on a copy with the
  redaction removed, the text-form tests fail and the JSON and log-capture tests pass. Suite
  totals on this branch: .NET 98, Java 116, PHP 147, Python 252, TypeScript 148, Go 75
  (the `tests/` package).
- **Python union wrappers, found in review.** The transaction-lookup wrappers
  (`GetTransactionById200Response`, `GetTransactionByMerchantTransactionId200Response`, from the
  stock anyOf template) and the list-row wrapper (`ListTransactions200ResponseInner`, from the
  oneOf fork) have their own `to_str()`, `pprint.pformat(self.model_dump())`, which dumps the
  wrapped model under snake_case keys; before this fix it printed `credit_card_number`, `cvv`
  and `replacement_card_number` verbatim (`repr()` and `str()` were already clean). Decision 4's
  rule covers them: the change goes into the existing oneOf fork, and elsewhere it is a
  post-generation step on the named files. So the oneOf fork's `to_str()` and a step on every
  model whose `to_str()` still returns the unaliased dump (today the two lookup wrappers) pass
  the dump through `_scrub_card_fields()`, which matches each listed name and its snake_case
  form. Generation fails if an unredacted wrapper `to_str()` survives. Against the ADR-SDK-023
  order this step is a fourth exception, beside .NET, Java and Go: a fork of the stock
  `model_anyof.mustache` could make the change and would touch only the two wrappers, but this
  decision forks no new model template.
- **Go premise check, found in review.** The Go step reads the type of every `CARD_FIELDS`
  field and fails generation unless it is `*string` or `NullableString` (printed as a pointer)
  or one of the two plain strings it redacts, so a listed field that a later spec makes
  required cannot start printing its value silently.
- **Measured: pattern checks on responses (the "to watch" consequence).** A
  `replacementCardNumber` outside `^[0-9]{13,25}$`:
  - Python: `from_dict` and `from_json` raise pydantic's `ValidationError`, whose text includes
    the value (`input_value=...`). The client turns it into `RapOutcomeUnknown` with a
    values-free message, but chains the `ValidationError` as its cause, so a logged traceback
    prints the value.
  - PHP: deserialization throws `InvalidArgumentException` whose message quotes the pattern, not
    the value; `charge()` turns it into an outcome-unknown error, also without the value.
  - In both, an approved charge carrying such a number fails as outcome unknown instead of
    returning. The platform's own pattern makes this unlikely; any change stays a separate
    decision (OQ-21 in `../open-items.md`).
