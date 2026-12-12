# Review instructions

Apply these to every pull request. Review only the files the pull request changes.

## Severity

Important means a finding from the security, PCI DSS or test sections below, or a defect that breaks behavior. Every OWASP, PCI DSS and other security finding is Important, never Nit.

Report no Nits. Leave out style, naming, formatting, refactoring ideas and anything CI already enforces.

## OWASP Top 10 (2021)

Check the changed files against all ten categories.

- A01 Broken Access Control: new endpoints or actions without authorization guards; object references (IDs, paths, filenames) used without verifying the caller owns them; paths that let a lower-privilege caller trigger a higher-privilege operation; CORS changes that widen the allowed origins.
- A02 Cryptographic Failures: sensitive data (PAN, credentials, PII, tokens) sent or stored in plaintext or in weak encoding (Base64, MD5, SHA-1); hardcoded IVs, predictable salts, static symmetric keys.
- A03 Injection: SQL, NoSQL, OS command and LDAP injection through unsanitized input; stored or reflected XSS; log injection through newlines or escape sequences in logged input.
- A04 Insecure Design: mandatory validation steps that can be skipped; negative quantities or amounts accepted; one-time tokens that can be replayed; no rate limit on a new sensitive operation (authentication, OTP, password reset); a threat-model control named in a referenced design doc that the change leaves out.
- A05 Security Misconfiguration: debug output or stack traces reachable in production paths; verbose errors that leak internal paths or versions; flags or config switches that disable a security control without a guard; config changes that loosen security settings.
- A06 Vulnerable and Outdated Components: new or changed dependencies with known CVEs or end-of-life versions; version pins loosened to a range that admits a vulnerable version.
- A07 Identification and Authentication Failures: broken session handling; tokens without expiry; insecure persistent tokens; new code paths that bypass multi-factor or step-up authentication.
- A08 Software and Data Integrity Failures: deserialization of untrusted data without type validation; webhooks or callbacks acted on without signature verification; updates or plugins loaded from unverified sources.
- A09 Security Logging and Monitoring Failures: security-relevant events (authentication failures, access denials, data mutations) that emit no log, metric or exception; changes that suppress error-level events below the monitoring threshold.
- A10 Server-Side Request Forgery: HTTP calls whose target URL comes from user or external-API input without an allowlist; new webhook, redirect or proxy endpoints that accept caller-supplied URLs.

## Other security holes

Do not stop at the OWASP list. Report any other weakness an attacker could use. Examples: race conditions and time-of-check to time-of-use gaps, path traversal, unsafe file upload or file handling, open redirects, mass assignment, secrets or internal data returned in responses, shell or dynamic code execution on untrusted input, resource exhaustion, timing side channels, insecure defaults, and CI/CD or infrastructure-as-code changes that widen access (public storage, open network rules, over-broad roles).

## PCI DSS v4.0

Scope is the application layer.

- Req 3, cardholder data: Luhn-valid 13 to 19 digit PANs outside test fixtures (a BIN prefix of 8 digits or fewer and the last 4 are permitted); logs that do not omit or mask PAN, CVV, expiry and cardholder name; cardholder data persisted outside approved storage paths.
- Req 3.5 and 4.2, cryptography: weak or deprecated algorithms; custom cryptography.
- Req 4, transmission: disabled TLS verification; hardcoded certificates or keys.
- Req 6.2.4, input validation: injection through unvalidated input in queries or templates; XSS in response bodies; external-API response fields written to storage or logs without bounds or format checks.
- Req 6.2.4, stored credentials, wherever code sends transactions to a payment gateway: a customer-initiated transaction must never send a network transaction ID to the gateway; a merchant-initiated transaction must carry the network transaction ID from the stored-credential chain when one exists; the initiator field drives the CIT/MIT signal and a recurring flag is only a legacy fallback; no enum value goes on the wire that is newer than the gateway API version the code pins.
- Req 7 and 8, access and authentication: hardcoded credentials, API keys, tokens or secrets in source or config; secrets kept outside the key vault or encrypted settings.
- Req 10, logging: new log statements that include PAN, CVV, full network transaction IDs or more personal data than audit requires; silent failure paths (null-guard returns, swallowed exceptions) on security-relevant operations.

## Tests

When the pull request description has a test plan, check that each item has a test in the change whose assertions prove it. Report each item with no such test.

## How to write findings

- One comment per problem. When a problem is both an OWASP and a PCI DSS finding, write one comment and tag both.
- Start with the tag, for example `[OWASP A03 / PCI Req 6.2.4]`. Then say what is wrong in one or two sentences. Then `Fix:` and the specific change. Include the corrected code when the fix is a few lines.
- Use plain words and short sentences. No preamble, no praise, no hedging. Do not restate the diff or describe how you checked.
- Say each thing once. The summary does not repeat the inline comments: give the count of findings and name the ones that must be fixed before merge.
- Do not list checks that passed.
