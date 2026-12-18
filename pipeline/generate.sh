#!/usr/bin/env bash
# Stage 2 — generate the six language cores (docs/pipeline-and-release.md §2).
#
# The only generation entry point, local and CI alike:
#   pipeline/generate.sh [--spec <path>] [language ...]     (default: all six)
#
# Guarantees (fail-closed, ADR-SDK-006/023):
#   * the spec input is the pinned gated artifact — downloaded from the pinned release
#     (or taken from --spec) and sha256-verified against spec/pin.yaml BEFORE any
#     generation; a mismatch refuses the run;
#   * the generator runs from the digest-pinned image in pipeline/generator-pin.yaml —
#     never a floating tag, never a local install;
#   * each languages/<lang>/core/ is wiped and fully regenerated, so deleted upstream
#     files surface in the regeneration diff (ADR-SDK-001).
#
# Requires: docker; gh (authenticated, or GH_TOKEN with read access to the platform
# repo) unless --spec is given. On Windows run from Git Bash.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

SPEC_PIN=spec/pin.yaml
GEN_PIN=pipeline/generator-pin.yaml
ALL_LANGS="dotnet java php typescript python go"

die() { echo "ERROR: $*" >&2; exit 1; }

# count_matches ERE FILE... : how many times ERE occurs across the FILEs. Zero is an
# answer; an unreadable FILE is not (cat fails, and pipefail fails the assignment that
# calls this). Always call it in an assignment: N=$(count_matches ...).
count_matches() {
  local re="$1"; shift
  cat -- "$@" | { grep -o -E -- "$re" || true; } | wc -l | tr -d ' '
}

# fail_if_found ERE MESSAGE FILE... : print every line of the FILEs that matches ERE
# (file:line:text, on stderr), then stop generation with MESSAGE. A grep error stops
# generation too.
fail_if_found() {
  local re="$1" msg="$2" rc=0; shift 2
  grep -n -E -- "$re" "$@" >&2 || rc=$?
  [ "$rc" -eq 1 ] || die "$msg"
}

# ADR-SDK-020 amendment of 2026-12-10 (SC-1078): the card fields whose value a generated
# model's text form prints as [scrubbed] (decision 3: full and masked card numbers and
# verification values). One entry per model, <Model>:<json name>[,<json name>...]. The
# .NET, Java and Python steps below derive their file and member names from it; the PHP,
# Python to_str() and TypeScript template forks carry the same JSON names, and
# check_card_field_list() fails generation when a fork's list differs from this one. A card
# field that a later spec adds joins this list by amending ADR-SDK-020 (decision 3).
CARD_FIELDS="CreditCard:number,cardVerificationCode PaymentMethodRecacheRequestPaymentMethodCreditCard:verificationValue RtnDataAdditionalTransactionData:fullPan PaymentMethodResponse:creditCardNumber,replacementCardNumber,cvv PaymentMethodWriteResponse:creditCardNumber,cvv TransactionListPaymentMethod:creditCardNumber"
# The distinct JSON names of CARD_FIELDS, in first-seen order, quoted and comma-separated:
# the exact list literal each template fork emits.
CARD_FIELD_NAMES_LITERAL=$(for e in $CARD_FIELDS; do tr ',' '\n' <<< "${e#*:}"; done | awk '!seen[$0]++ { printf "%s\047%s\047", (n++ ? ", " : ""), $0 }')

# snake_case Name : the python generator's file and field naming (CreditCard -> credit_card).
snake_case() { sed -E 's/([a-z0-9])([A-Z])/\1_\2/g' <<< "$1" | tr '[:upper:]' '[:lower:]'; }

# check_card_field_list FILE... : each FILE must carry the CARD_FIELD_NAMES_LITERAL list
# exactly once (the template fork's copy of CARD_FIELDS).
check_card_field_list() {
  local f n
  for f in "$@"; do
    [ -f "$f" ] || die "$f not found: the card-field list check (ADR-SDK-020 amendment) has no target."
    n=$(grep -c -F -- "[$CARD_FIELD_NAMES_LITERAL]" "$f" || true)
    [ "$n" = "1" ] || die "$f does not carry the card-field list [$CARD_FIELD_NAMES_LITERAL] exactly once (found $n): the template fork and CARD_FIELDS in pipeline/generate.sh differ (ADR-SDK-020 amendment)."
  done
}

usage() {
  sed -n '2,17p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
}

SPEC_PATH=""
LANGS=""
while [ $# -gt 0 ]; do
  case "$1" in
    --spec)
      [ $# -ge 2 ] || die "--spec requires a path"
      SPEC_PATH="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    -*) die "unknown option: $1" ;;
    *) LANGS="$LANGS $1"; shift ;;
  esac
done
[ -n "$LANGS" ] || LANGS="$ALL_LANGS"
for LANG_ID in $LANGS; do
  case " $ALL_LANGS " in
    *" $LANG_ID "*) ;;
    *) die "unknown language '$LANG_ID' (expected one of: $ALL_LANGS)" ;;
  esac
done

# --- read the pins (same parsing style as pipeline stage 1) -----------------------------
for f in "$SPEC_PIN" "$GEN_PIN"; do
  [ -f "$f" ] || die "$f is missing — the pin set is incomplete."
done
PIN_REPO=$(grep -m1 -E '^repo:' "$SPEC_PIN" | awk '{print $2}')
PIN_TAG=$(grep -m1 -E '^releaseTag:' "$SPEC_PIN" | awk '{print $2}')
PIN_SHA=$(grep -m1 -E '^  openapi\.bundled\.yaml:' "$SPEC_PIN" | awk '{print $2}')
GEN_IMAGE=$(grep -m1 -E '^image:' "$GEN_PIN" | awk '{print $2}')
GEN_DIGEST=$(grep -m1 -E '^imageDigest:' "$GEN_PIN" | awk '{print $2}')
for v in "$PIN_REPO" "$PIN_TAG" "$PIN_SHA" "$GEN_IMAGE" "$GEN_DIGEST"; do
  [ -n "$v" ] || die "a required pin field is empty (spec/pin.yaml or pipeline/generator-pin.yaml)."
done
# Run by digest only (ADR-SDK-023) — the tag part of `image:` is documentation.
IMAGE_REF="${GEN_IMAGE%%:*}@${GEN_DIGEST}"

# --- resolve + verify the spec artifact (ADR-SDK-006: verify BEFORE generating) ---------
if [ -z "$SPEC_PATH" ]; then
  CACHE_DIR="$REPO_ROOT/.spec-work/$(printf '%s' "$PIN_TAG" | tr '/' '_')"
  SPEC_PATH="$CACHE_DIR/openapi.bundled.yaml"
  CACHED_SHA=""
  [ -f "$SPEC_PATH" ] && CACHED_SHA=$(sha256sum "$SPEC_PATH" | awk '{print $1}')
  if [ "$CACHED_SHA" != "$PIN_SHA" ]; then
    command -v gh >/dev/null 2>&1 || die "gh is required to download the pinned artifact (or pass --spec <path>)."
    rm -rf "$CACHE_DIR"; mkdir -p "$CACHE_DIR"
    echo "==> Downloading pinned artifact: $PIN_REPO @ $PIN_TAG"
    gh release download "$PIN_TAG" --repo "$PIN_REPO" --pattern openapi.bundled.yaml --dir "$CACHE_DIR"
  fi
fi
[ -f "$SPEC_PATH" ] || die "spec artifact not found: $SPEC_PATH"
ACTUAL_SHA=$(sha256sum "$SPEC_PATH" | awk '{print $1}')
[ "$ACTUAL_SHA" = "$PIN_SHA" ] || die "spec artifact sha256 ($ACTUAL_SHA) does not match spec/pin.yaml ($PIN_SHA) — refusing to generate (ADR-SDK-006)."
echo "==> Spec artifact verified: $PIN_TAG (sha256 ${PIN_SHA:0:12}…)"
echo "==> Generator toolchain: $IMAGE_REF"

# --- docker invocation plumbing ----------------------------------------------------------
SPEC_DIR="$(cd "$(dirname "$SPEC_PATH")" && pwd)"
SPEC_FILE="$(basename "$SPEC_PATH")"

# Git Bash (MSYS) rewrites container paths like /local unless conversion is disabled;
# Docker Desktop wants Windows-style host paths on the left of -v.
host_path() {
  if command -v cygpath >/dev/null 2>&1; then cygpath -m "$1"; else printf '%s\n' "$1"; fi
}
HOST_REPO="$(host_path "$REPO_ROOT")"
HOST_SPEC_DIR="$(host_path "$SPEC_DIR")"
case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) export MSYS_NO_PATHCONV=1 ;; esac

# On Linux CI, run as the invoking user so the regenerated tree stays diffable/cleanable.
DOCKER_USER=""
if [ "$(uname -s)" = "Linux" ]; then DOCKER_USER="--user $(id -u):$(id -g)"; fi

# --- generate ----------------------------------------------------------------------------
for LANG_ID in $LANGS; do
  OUT_DIR="languages/$LANG_ID/core"
  CFG_DIR="pipeline/$LANG_ID"
  for f in "$CFG_DIR/config.yaml" "$CFG_DIR/.openapi-generator-ignore"; do
    [ -f "$f" ] || die "$f is missing."
  done
  echo "==> [$LANG_ID] regenerating $OUT_DIR"
  rm -rf "$OUT_DIR"
  mkdir -p "$OUT_DIR"
  # shellcheck disable=SC2086  # DOCKER_USER intentionally word-splits
  docker run --rm $DOCKER_USER \
    -v "$HOST_REPO:/local" \
    -v "$HOST_SPEC_DIR:/spec:ro" \
    "$IMAGE_REF" generate \
    -i "/spec/$SPEC_FILE" \
    -c "/local/$CFG_DIR/config.yaml" \
    -t "/local/$CFG_DIR/templates" \
    -o "/local/$OUT_DIR" \
    --ignore-file-override "/local/$CFG_DIR/.openapi-generator-ignore" \
    > /dev/null
  if [ "$LANG_ID" = "python" ]; then
    # ADR-SDK-034 (SC-886): an SDK never refuses a request because a model field is longer
    # than the spec's maxLength; the platform decides. The python generator hands the model
    # template each field's whole declaration as one precomputed string (x-py-typing), so a
    # template fork cannot drop one constraint. This step removes `max_length=N` from string
    # annotations (`Annotated[str, Field(...)]`) in models/ only (never api/: path and query
    # parameter checks stay), inside the same pinned image so the bytes match on every host.
    # Any max_length left anywhere in models/ (a list bound, or a shape this pattern misses)
    # fails generation instead of passing silently.
    PY_MODELS="$OUT_DIR/revaly_sdk_core/models"
    [ -d "$PY_MODELS" ] || die "python models directory $PY_MODELS not found (package rename?)."
    # shellcheck disable=SC2086  # DOCKER_USER intentionally word-splits
    docker run --rm $DOCKER_USER --entrypoint sh \
      -v "$HOST_REPO:/local" \
      "$IMAGE_REF" -c \
      "find '/local/$PY_MODELS' -name '*.py' -exec sed -E -i '/^    [a-z_0-9]+: /s/Annotated\[str, Field\(([^()]*), max_length=[0-9]+\)\]/Annotated[str, Field(\1)]/' {} +"
    if grep -rnE 'max_length=[0-9]' "$PY_MODELS" > /dev/null; then
      die "max_length survived in $PY_MODELS (ADR-SDK-034); extend the strip pattern."
    fi
    # ADR-SDK-034 amendment of 2026-11-26 (SC-1018): for the rtnData block (RtnData and its
    # ten nested models, the only schemas the platform exempts) the SDK never refuses a
    # value because it breaks a documented pattern, minimum or minLength; the platform
    # decides. In models/rtn_data*.py only, this step removes `ge=N` and `min_length=N` from
    # the field annotations (`Field(strict=True, ge=N)` and `Field(min_length=N, strict=True)`
    # both become `Field(strict=True)`) and deletes each `_validate_regular_expression`
    # validator together with the blank line before it, which is exactly what the template's
    # x-regex section prints. `strict=True` (the type check), the datetime type and the enum
    # validators stay. It runs after the SC-886 step, whose output shape
    # (`Field(min_length=N, strict=True)`) it matches, inside the same pinned image, and the
    # program reaches perl on stdin so no host shell or Windows command line rewrites it.
    # Generation fails if the glob matches no file, if a ge=, gt=, min_length= or regex
    # validator survives in the family, if the strict=True or enum validator count moves, or
    # if the family's line count is not the old count less 13 per regex validator. These
    # checks cannot see an edit that keeps the line count; the tests pin the rest (types on
    # construction, assignment and from_dict). Re-check the patterns on any generator upgrade.
    PY_RTN=( "$PY_MODELS"/rtn_data*.py )
    [ -f "${PY_RTN[0]}" ] || die "no $PY_MODELS/rtn_data*.py: the rtnData family was renamed or moved; fix the SC-1018 step's glob (ADR-SDK-034)."
    PY_STRICT=$(count_matches 'strict=True' "${PY_RTN[@]}")
    PY_ENUMS=$(count_matches '_validate_enum\(cls, value\):' "${PY_RTN[@]}")
    PY_REGEX=$(count_matches '_validate_regular_expression\(cls, value\):' "${PY_RTN[@]}")
    PY_LINES=$(cat -- "${PY_RTN[@]}" | wc -l | tr -d ' ')
    # shellcheck disable=SC2086  # DOCKER_USER intentionally word-splits
    docker run --rm -i $DOCKER_USER --entrypoint perl \
      -v "$HOST_REPO:/local" -w /local \
      "$IMAGE_REF" -0777 -i -p - "${PY_RTN[@]}" <<'PERL'
s/(Annotated\[\w+, )Field\(strict=True, ge=-?[0-9.]+\)\]/${1}Field(strict=True)]/g;
s/(Annotated\[\w+, )Field\(min_length=[0-9]+, strict=True\)\]/${1}Field(strict=True)]/g;
s/^\n    \@field_validator\('([a-z_0-9]+)'\)\n    def \1_validate_regular_expression\(cls, value\):\n        """Validates the regular expression"""\n        if value is None:\n            return value\n\n        if not isinstance\(value, str\):\n            value = str\(value\)\n\n        if not re\.match\(r"[^\n]*", value\):\n            raise ValueError\(r"must validate the regular expression [^\n]*"\)\n        return value\n//mg;
PERL
    fail_if_found '\bg[et]=|min_length=|_validate_regular_expression' \
      "a pattern, minimum or minLength check survived in $PY_MODELS/rtn_data*.py (lines above): extend the SC-1018 step's patterns (ADR-SDK-034)." \
      "${PY_RTN[@]}"
    N=$(count_matches 'strict=True' "${PY_RTN[@]}")
    [ "$N" = "$PY_STRICT" ] || die "the SC-1018 step changed the strict=True count in $PY_MODELS/rtn_data*.py from $PY_STRICT to $N: it removed a type check (ADR-SDK-034 keeps types)."
    N=$(count_matches '_validate_enum\(cls, value\):' "${PY_RTN[@]}")
    [ "$N" = "$PY_ENUMS" ] || die "the SC-1018 step changed the enum validator count in $PY_MODELS/rtn_data*.py from $PY_ENUMS to $N."
    N=$(cat -- "${PY_RTN[@]}" | wc -l | tr -d ' ')
    [ "$N" = "$((PY_LINES - 13 * PY_REGEX))" ] || die "$PY_MODELS/rtn_data*.py has $N lines after the SC-1018 step, expected $((PY_LINES - 13 * PY_REGEX)) ($PY_LINES less 13 for each of the $PY_REGEX regex validators): the step removed or added other lines."
  fi
  if [ "$LANG_ID" = "php" ]; then
    # ADR-SDK-034 amendment of 2026-11-26 (SC-1018): for the rtnData block (RtnData and its
    # ten nested models, the only schemas the platform exempts) the setters neither refuse a
    # value that breaks a documented pattern, minimum or minLength nor replace an unlisted
    # value with the *_UNKNOWN_DEFAULT_OPEN_API sentinel; the platform decides. The stock
    # template has no per-model switch, so this step edits lib/Model/RtnData*.php only,
    # inside the pinned image, and only deletes whole lines: each setter check whose message
    # reads "must be bigger than" or "must conform to the pattern" (3 lines: the minLength,
    # minimum and pattern checks), each setter sentinel coercion (4 lines), and each
    # listInvalidProperties() pattern, minLength and minimum entry (4 lines) and value-list
    # entry (9 lines), each with the blank line after it. The blank lines around a setter's
    # validation section stay: the shape the SC-886 maxLength removal already leaves. The
    # non-null guards, the *_UNKNOWN_DEFAULT_OPEN_API constants, the get*AllowableValues()
    # methods, valid() and every file outside the family stay. Generation fails if the glob
    # matches no file, if any of those checks survives in the family, if the non-null guard,
    # constant or get*AllowableValues() count moves, or if the family's line count is not the
    # old count less the lines of the removed checks. These checks cannot see an edit that
    # keeps the line count; the tests pin the rest. Re-check the patterns on any generator
    # upgrade.
    PHP_MODELS="$OUT_DIR/lib/Model"
    PHP_RTN=( "$PHP_MODELS"/RtnData*.php )
    [ -f "${PHP_RTN[0]}" ] || die "no $PHP_MODELS/RtnData*.php: the rtnData family was renamed or moved; fix the SC-1018 step's glob (ADR-SDK-034)."
    PHP_GUARDS=$(count_matches 'non-nullable [a-z_0-9]+ cannot be null' "${PHP_RTN[@]}")
    PHP_CONSTS=$(count_matches 'const [A-Z0-9_]+_UNKNOWN_DEFAULT_OPEN_API =' "${PHP_RTN[@]}")
    PHP_GETTERS=$(count_matches 'public function get[A-Za-z0-9]+AllowableValues\(\)' "${PHP_RTN[@]}")
    PHP_THROWS=$(count_matches 'when calling [A-Za-z0-9_]+\.[A-Za-z0-9_]*, must (be bigger than|conform to the pattern)' "${PHP_RTN[@]}")
    PHP_COERCE=$(count_matches '= self::[A-Z0-9_]+_UNKNOWN_DEFAULT_OPEN_API;' "${PHP_RTN[@]}")
    PHP_ENTRIES=$(count_matches '\$invalidProperties\[\] = "invalid value for [^,]+, (must be conform to the pattern|the character length must be bigger than|must be bigger than)' "${PHP_RTN[@]}")
    PHP_ENUMS=$(count_matches '"invalid value .%s. for [^,]+, must be one of .%s.",' "${PHP_RTN[@]}")
    PHP_LINES=$(cat -- "${PHP_RTN[@]}" | wc -l | tr -d ' ')
    # shellcheck disable=SC2086  # DOCKER_USER intentionally word-splits
    docker run --rm -i $DOCKER_USER --entrypoint perl \
      -v "$HOST_REPO:/local" -w /local \
      "$IMAGE_REF" -0777 -i -p - "${PHP_RTN[@]}" <<'PERL'
s/^        if \([^\n]*\) \{\n            throw new \\InvalidArgumentException\(['"]invalid (?:value|length) for \\?\$[a-z_0-9]+ when calling \w+\.\w*, must (?:be bigger than|conform to the pattern) [^\n]*\);\n        \}\n//mg;
s/^        \$allowedValues = \$this->get\w+AllowableValues\(\);\n        if \((?:!is_null\(\$[a-z_0-9]+\) && )?!in_array\(\$([a-z_0-9]+), \$allowedValues, true\)\) \{\n            \$\1 = self::\w+_UNKNOWN_DEFAULT_OPEN_API;\n        \}\n//mg;
s/^        if \([^\n]*\) \{\n            \$invalidProperties\[\] = "invalid value for '[a-z_0-9]+', (?:must be conform to the pattern|the character length must be bigger than|must be bigger than) [^\n]*";\n        \}\n\n//mg;
s/^        \$allowedValues = \$this->get\w+AllowableValues\(\);\n        if \(!is_null\(\$this->container\['([a-z_0-9]+)'\]\) && !in_array\(\$this->container\['\1'\], \$allowedValues, true\)\) \{\n            \$invalidProperties\[\] = sprintf\(\n                "invalid value '%s' for '\1', must be one of '%s'",\n                \$this->container\['\1'\],\n                implode\("', '", \$allowedValues\)\n            \);\n        \}\n\n//mg;
PERL
    fail_if_found 'preg_match\(|mb_strlen\(|must be bigger than|conform to the pattern|_UNKNOWN_DEFAULT_OPEN_API;|"Invalid value|must be one of' \
      "a pattern, minimum, minLength or value-list check survived in $PHP_MODELS/RtnData*.php (lines above): extend the SC-1018 step's patterns (ADR-SDK-034)." \
      "${PHP_RTN[@]}"
    N=$(count_matches 'non-nullable [a-z_0-9]+ cannot be null' "${PHP_RTN[@]}")
    [ "$N" = "$PHP_GUARDS" ] || die "the SC-1018 step changed the non-null guard count in $PHP_MODELS/RtnData*.php from $PHP_GUARDS to $N (ADR-SDK-034 keeps them)."
    N=$(count_matches 'const [A-Z0-9_]+_UNKNOWN_DEFAULT_OPEN_API =' "${PHP_RTN[@]}")
    [ "$N" = "$PHP_CONSTS" ] || die "the SC-1018 step changed the *_UNKNOWN_DEFAULT_OPEN_API constant count in $PHP_MODELS/RtnData*.php from $PHP_CONSTS to $N (public API)."
    N=$(count_matches 'public function get[A-Za-z0-9]+AllowableValues\(\)' "${PHP_RTN[@]}")
    [ "$N" = "$PHP_GETTERS" ] || die "the SC-1018 step changed the get*AllowableValues() count in $PHP_MODELS/RtnData*.php from $PHP_GETTERS to $N (public API)."
    EXPECT=$((PHP_LINES - 3 * PHP_THROWS - 4 * PHP_COERCE - 4 * PHP_ENTRIES - 9 * PHP_ENUMS))
    N=$(cat -- "${PHP_RTN[@]}" | wc -l | tr -d ' ')
    [ "$N" = "$EXPECT" ] || die "$PHP_MODELS/RtnData*.php has $N lines after the SC-1018 step, expected $EXPECT ($PHP_LINES less 3 x $PHP_THROWS setter checks, 4 x $PHP_COERCE coercions, 4 x $PHP_ENTRIES rule entries, 9 x $PHP_ENUMS value-list entries): the step removed or added other lines."
    # ADR-SDK-020 amendment of 2026-12-10 (SC-1078): the model_generic.mustache fork's
    # __toString() and __debugInfo() print [scrubbed] for the card fields; its list must
    # match CARD_FIELDS.
    check_card_field_list "$PHP_MODELS/CreditCard.php" "$PHP_MODELS/PaymentMethodResponse.php"
  fi
  if [ "$LANG_ID" = "dotnet" ]; then
    # ADR-SDK-020 amendment of 2026-12-10 (SC-1078), decision 4: a model's ToString() prints
    # [scrubbed] in place of a non-null card field (CARD_FIELDS). The stock model template
    # prints every property verbatim and selects no field by name, and forking it would
    # take on the template that emits every model's properties, constructors and equality;
    # the amendment makes this step an exception to the ADR-SDK-023 order for that reason.
    # In the named Model/*.cs files only, inside the pinned image, it rewrites the one
    # ToString() line of each listed property from `.Append(X)` to
    # `.Append(X != null ? "[scrubbed]" : null)`, so a null or absent value prints as
    # today (nothing). Values, properties and the JSON converters are untouched; a parent's
    # ToString() calls the nested model's, so nested models are covered. Generation fails if
    # a file or a property's ToString() line is missing or not unique, if an unredacted
    # line survives, or if a file's line count moves. Re-check on any generator upgrade.
    DN_MODELS="$OUT_DIR/src/Revaly.Sdk.Core/Model"
    DN_FILES=(); DN_MAP=""
    for ENTRY in $CARD_FIELDS; do
      F="$DN_MODELS/${ENTRY%%:*}.cs"
      [ -f "$F" ] || die "$F not found: a CARD_FIELDS model was renamed or removed; amend ADR-SDK-020 decision 3 and CARD_FIELDS."
      PROPS=""
      for NAME in $(tr ',' ' ' <<< "${ENTRY#*:}"); do
        P="${NAME^}"
        N=$(count_matches "sb\.Append\(\"  $P: \"\)\.Append\($P\)\.Append\(" "$F")
        [ "$N" = "1" ] || die "$F has $N ToString() lines for $P, expected 1: the SC-1078 step cannot redact it (ADR-SDK-020 amendment)."
        PROPS="${PROPS:+$PROPS|}$P"
      done
      DN_FILES+=( "$F" ); DN_MAP="${DN_MAP:+$DN_MAP;}${ENTRY%%:*}.cs=$PROPS"
    done
    DN_LINES=$(cat -- "${DN_FILES[@]}" | wc -l | tr -d ' ')
    # shellcheck disable=SC2086  # DOCKER_USER intentionally word-splits
    docker run --rm -i $DOCKER_USER --entrypoint perl \
      -e "REDACT_MAP=$DN_MAP" -v "$HOST_REPO:/local" -w /local \
      "$IMAGE_REF" -0777 -i -p - "${DN_FILES[@]}" <<'PERL'
BEGIN { %map = map { split /=/, $_, 2 } split /;/, $ENV{REDACT_MAP}; }
($base) = $ARGV =~ m{([^/]+)$}; $p = $map{$base};
s/^(            sb\.Append\("  ($p): "\)\.Append\()\2\)/${1}$2 != null ? "[scrubbed]" : null)/mg;
PERL
    for ENTRY in $CARD_FIELDS; do
      F="$DN_MODELS/${ENTRY%%:*}.cs"
      for NAME in $(tr ',' ' ' <<< "${ENTRY#*:}"); do
        P="${NAME^}"
        N=$(count_matches "sb\.Append\(\"  $P: \"\)\.Append\($P != null \? \"\[scrubbed\]\" : null\)\.Append\(" "$F")
        [ "$N" = "1" ] || die "$F: the SC-1078 step did not redact the ToString() line of $P (ADR-SDK-020 amendment)."
      done
    done
    fail_if_found "sb\.Append\(\"  ([A-Za-z]+): \"\)\.Append\(($(sed -E 's/[^ ]*://g; s/,/|/g; s/ /|/g' <<< "$CARD_FIELDS" | sed -E 's/(^|\|)([a-z])/\1\u\2/g'))\)\." \
      "an unredacted ToString() line for a card field survived in $DN_MODELS (lines above): extend the SC-1078 step (ADR-SDK-020 amendment)." \
      "${DN_FILES[@]}"
    N=$(cat -- "${DN_FILES[@]}" | wc -l | tr -d ' ')
    [ "$N" = "$DN_LINES" ] || die "the SC-1078 step changed the line count of the redacted .NET models from $DN_LINES to $N: it removed or added lines."
  fi
  if [ "$LANG_ID" = "java" ]; then
    # ADR-SDK-020 amendment of 2026-12-10 (SC-1078), decision 4: a model's toString() prints
    # [scrubbed] in place of a card field (CARD_FIELDS) that holds a value. The stock
    # pojo.mustache prints every field verbatim and selects no field by name, and forking
    # it would take on the template that emits every model; the amendment makes this step
    # an exception to the ADR-SDK-023 order for that reason. In the named model/*.java
    # files only, inside the pinned image, it rewrites the one toString() line of each
    # listed field: a String field prints `[scrubbed]` when non-null (null prints "null" as
    # today); a JsonNullable<String> field prints `[scrubbed]` only when its value is
    # present and non-null, so an absent field (JsonNullable.undefined) and an explicit
    # null (JsonNullable[null]) print as today. Values, getters, Jackson and
    # toUrlQueryString() are untouched; a parent's toString() calls the nested model's.
    # Generation fails if a file, a field declaration of either type, or a field's
    # toString() line is missing or not unique, if an unredacted line survives, or if a
    # file's line count moves. Re-check on any generator upgrade.
    JV_MODELS="$OUT_DIR/src/main/java/co/revaly/sdk/core/model"
    JV_FILES=(); JV_MAP=""
    for ENTRY in $CARD_FIELDS; do
      F="$JV_MODELS/${ENTRY%%:*}.java"
      [ -f "$F" ] || die "$F not found: a CARD_FIELDS model was renamed or removed; amend ADR-SDK-020 decision 3 and CARD_FIELDS."
      for NAME in $(tr ',' ' ' <<< "${ENTRY#*:}"); do
        N=$(count_matches "^  private (String $NAME;|JsonNullable<String> $NAME = JsonNullable\.<String>undefined\(\);)" "$F")
        [ "$N" = "1" ] || die "$F declares $NAME $N times as String or JsonNullable<String>, expected 1: the SC-1078 step does not handle its type (ADR-SDK-020 amendment)."
        N=$(count_matches "sb\.append\(\"    $NAME: \"\)\.append\(toIndentedString\($NAME\)\)\.append\(" "$F")
        [ "$N" = "1" ] || die "$F has $N toString() lines for $NAME, expected 1: the SC-1078 step cannot redact it (ADR-SDK-020 amendment)."
      done
      JV_FILES+=( "$F" ); JV_MAP="${JV_MAP:+$JV_MAP;}${ENTRY%%:*}.java=$(tr ',' '|' <<< "${ENTRY#*:}")"
    done
    JV_LINES=$(cat -- "${JV_FILES[@]}" | wc -l | tr -d ' ')
    # shellcheck disable=SC2086  # DOCKER_USER intentionally word-splits
    docker run --rm -i $DOCKER_USER --entrypoint perl \
      -e "REDACT_MAP=$JV_MAP" -v "$HOST_REPO:/local" -w /local \
      "$IMAGE_REF" -0777 -i -p - "${JV_FILES[@]}" <<'PERL'
BEGIN { %map = map { split /=/, $_, 2 } split /;/, $ENV{REDACT_MAP}; }
($base) = $ARGV =~ m{([^/]+)$};
for $f (split /\|/, $map{$base}) {
  $expr = /^  private JsonNullable<String> \Q$f\E = /m
    ? "$f != null && $f.isPresent() && $f.get() != null ? \"[scrubbed]\" : $f"
    : "$f == null ? null : \"[scrubbed]\"";
  s/^(    sb\.append\("    \Q$f\E: "\)\.append\(toIndentedString\()\Q$f\E\)\)/${1}$expr))/m;
}
PERL
    for ENTRY in $CARD_FIELDS; do
      F="$JV_MODELS/${ENTRY%%:*}.java"
      for NAME in $(tr ',' ' ' <<< "${ENTRY#*:}"); do
        N=$(count_matches "sb\.append\(\"    $NAME: \"\)\.append\(toIndentedString\($NAME (== null \? null : \"\[scrubbed\]\"|!= null && $NAME\.isPresent\(\) && $NAME\.get\(\) != null \? \"\[scrubbed\]\" : $NAME)\)\)\.append\(" "$F")
        [ "$N" = "1" ] || die "$F: the SC-1078 step did not redact the toString() line of $NAME (ADR-SDK-020 amendment)."
      done
    done
    fail_if_found "sb\.append\(\"    [A-Za-z]+: \"\)\.append\(toIndentedString\(($(sed -E 's/[^ ]*://g; s/,/|/g; s/ /|/g' <<< "$CARD_FIELDS"))\)\)" \
      "an unredacted toString() line for a card field survived in $JV_MODELS (lines above): extend the SC-1078 step (ADR-SDK-020 amendment)." \
      "${JV_FILES[@]}"
    N=$(cat -- "${JV_FILES[@]}" | wc -l | tr -d ' ')
    [ "$N" = "$JV_LINES" ] || die "the SC-1078 step changed the line count of the redacted Java models from $JV_LINES to $N: it removed or added lines."
  fi
  if [ "$LANG_ID" = "python" ]; then
    # ADR-SDK-020 amendment of 2026-12-10 (SC-1078), decision 4: pydantic's repr() and str()
    # leave the card fields (CARD_FIELDS) out. pydantic's documented switch is
    # `repr=False` on the field, and a template cannot add it to one field because the
    # generator hands the template each field declaration as one precomputed string (the
    # SC-886 reason). In the named models/*.py files only, inside the pinned image, this
    # step inserts `repr=False, ` as the first argument of the assigned `= Field(` of each
    # listed field. model_dump(), to_dict() and to_json() are untouched; to_str() is the
    # model_generic.mustache fork's (its card-field list is checked below). Generation
    # fails if a file or a field declaration is missing or not unique, if a listed field
    # lacks repr=False afterwards, if any other line gains it, or if a file's line count
    # moves. Re-check on any generator upgrade.
    PY_FILES=(); PY_MAP=""; PY_COUNT=0
    for ENTRY in $CARD_FIELDS; do
      F="$PY_MODELS/$(snake_case "${ENTRY%%:*}").py"
      [ -f "$F" ] || die "$F not found: a CARD_FIELDS model was renamed or removed; amend ADR-SDK-020 decision 3 and CARD_FIELDS."
      FIELDS=""
      for NAME in $(tr ',' ' ' <<< "${ENTRY#*:}"); do
        S=$(snake_case "$NAME")
        N=$(count_matches "^    $S: .* = Field\(" "$F")
        [ "$N" = "1" ] || die "$F declares $S $N times with an assigned Field(...), expected 1: the SC-1078 step cannot mark it (ADR-SDK-020 amendment)."
        FIELDS="${FIELDS:+$FIELDS|}$S"; PY_COUNT=$((PY_COUNT + 1))
      done
      PY_FILES+=( "$F" ); PY_MAP="${PY_MAP:+$PY_MAP;}$(basename "$F")=$FIELDS"
    done
    fail_if_found 'Field\(repr=False' "repr=False is already in a redacted Python model before the SC-1078 step (lines above): the generator or a template changed; re-check the step." "${PY_FILES[@]}"
    PY_LINES=$(cat -- "${PY_FILES[@]}" | wc -l | tr -d ' ')
    # shellcheck disable=SC2086  # DOCKER_USER intentionally word-splits
    docker run --rm -i $DOCKER_USER --entrypoint perl \
      -e "REDACT_MAP=$PY_MAP" -v "$HOST_REPO:/local" -w /local \
      "$IMAGE_REF" -0777 -i -p - "${PY_FILES[@]}" <<'PERL'
BEGIN { %map = map { split /=/, $_, 2 } split /;/, $ENV{REDACT_MAP}; }
($base) = $ARGV =~ m{([^/]+)$}; $p = $map{$base};
s/^(    (?:$p): [^\n]*? = Field\()/${1}repr=False, /mg;
PERL
    for ENTRY in $CARD_FIELDS; do
      F="$PY_MODELS/$(snake_case "${ENTRY%%:*}").py"
      for NAME in $(tr ',' ' ' <<< "${ENTRY#*:}"); do
        S=$(snake_case "$NAME")
        N=$(count_matches "^    $S: .* = Field\(repr=False, " "$F")
        [ "$N" = "1" ] || die "$F: the SC-1078 step did not mark $S with repr=False (ADR-SDK-020 amendment)."
      done
    done
    N=$(count_matches 'Field\(repr=False' "${PY_FILES[@]}")
    [ "$N" = "$PY_COUNT" ] || die "the SC-1078 step wrote repr=False $N times in the redacted Python models, expected $PY_COUNT (one per card field)."
    N=$(cat -- "${PY_FILES[@]}" | wc -l | tr -d ' ')
    [ "$N" = "$PY_LINES" ] || die "the SC-1078 step changed the line count of the redacted Python models from $PY_LINES to $N: it removed or added lines."
    # ADR-SDK-020 amendment of 2026-12-10 (SC-1078), decision 4, union wrappers: a wrapper
    # prints its own to_str(), pprint.pformat(self.model_dump()), which dumps the wrapped
    # model under python field names. The oneOf fork (model_oneof.mustache) prints it
    # through its own _scrub_card_fields(); the transaction-lookup wrappers come from the
    # stock anyOf template. A fork of model_anyof.mustache could make this change and would
    # touch only those files, but decision 4 forks no new model template ("elsewhere it is a
    # post-generation step"), so this step is an exception to the ADR-SDK-023 order, recorded
    # in its step table. It edits them: every
    # models/*.py whose to_str() still returns the unaliased dump gets that line changed to
    # pass the dump through _scrub_card_fields(), and a module-level _CARD_FIELDS list
    # (CARD_FIELDS), _CARD_FIELD_KEYS (each name and its snake_case form) and
    # _scrub_card_fields() appended. Inside the pinned image. Generation fails if no file
    # matches (the premise changed), if a target lacks `import re` or `import pprint`, if an
    # unredacted wrapper to_str() survives anywhere in models/, or if a target's line count
    # is not the old count plus the appended block.
    mapfile -t PY_WRAPPERS < <(grep -l -E '^        return pprint\.pformat\(self\.model_dump\(\)\)$' "$PY_MODELS"/*.py || true)
    [ "${#PY_WRAPPERS[@]}" -gt 0 ] || die "no model in $PY_MODELS has the stock anyOf to_str() the SC-1078 wrapper step edits: the generator or the spec changed; re-check the step (ADR-SDK-020 amendment)."
    PY_WRAPPER_BLOCK=$(printf '%s\n' \
      "" \
      "" \
      "# ADR-SDK-020 amendment of 2026-12-10 (SC-1078): appended by the post-generation step in" \
      "# pipeline/generate.sh. to_str() replaces the value of each card field (CARD_FIELDS) by" \
      "# [scrubbed] at every depth; the wrapper's model_dump() keys the wrapped model by python" \
      "# field name, so the snake_case form of each name is matched too." \
      "_CARD_FIELDS = frozenset([$CARD_FIELD_NAMES_LITERAL])" \
      "_CARD_FIELD_KEYS = _CARD_FIELDS | frozenset(re.sub(r\"(?<!^)(?=[A-Z])\", \"_\", name).lower() for name in _CARD_FIELDS)" \
      "" \
      "" \
      "def _scrub_card_fields(value: object) -> object:" \
      "    \"\"\"Copies a dumped wrapper tree with the value of each card field that holds one" \
      "    replaced by [scrubbed], at every depth.\"\"\"" \
      "    if isinstance(value, dict):" \
      "        return {" \
      "            key: \"[scrubbed]\" if key in _CARD_FIELD_KEYS and item is not None else _scrub_card_fields(item)" \
      "            for key, item in value.items()" \
      "        }" \
      "    if isinstance(value, (list, tuple)):" \
      "        return [_scrub_card_fields(item) for item in value]" \
      "    return value")
    PY_WRAPPER_BLOCK_LINES=$(printf '%s\n' "$PY_WRAPPER_BLOCK" | wc -l | tr -d ' ')
    for F in "${PY_WRAPPERS[@]}"; do
      for IMP in re pprint; do
        N=$(count_matches "^import $IMP( |$)" "$F")
        [ "$N" -ge 1 ] || die "$F does not import $IMP at module level: the SC-1078 wrapper step's appended code would fail (ADR-SDK-020 amendment)."
      done
      N=$(count_matches '^        return pprint\.pformat\(self\.model_dump\(\)\)$' "$F")
      [ "$N" = "1" ] || die "$F has $N unaliased to_str() returns, expected 1: the SC-1078 wrapper step cannot edit it."
      fail_if_found '^_CARD_FIELDS = |^def _scrub_card_fields\(' "$F already defines the SC-1078 wrapper helpers (lines above): the step would duplicate them." "$F"
      L0=$(wc -l < "$F" | tr -d ' ')
      # shellcheck disable=SC2086  # DOCKER_USER intentionally word-splits
      docker run --rm -i $DOCKER_USER --entrypoint perl \
        -v "$HOST_REPO:/local" -w /local \
        "$IMAGE_REF" -0777 -i -p - "$F" <<'PERL'
s/^        return pprint\.pformat\(self\.model_dump\(\)\)$/        return pprint.pformat(_scrub_card_fields(self.model_dump()))/m;
PERL
      # shellcheck disable=SC2086  # DOCKER_USER intentionally word-splits
      printf '%s\n' "$PY_WRAPPER_BLOCK" | docker run --rm -i $DOCKER_USER --entrypoint sh \
        -v "$HOST_REPO:/local" -w /local \
        "$IMAGE_REF" -c "cat >> '/local/$F'"
      N=$(wc -l < "$F" | tr -d ' ')
      [ "$N" = "$((L0 + PY_WRAPPER_BLOCK_LINES))" ] || die "$F has $N lines after the SC-1078 wrapper step, expected $((L0 + PY_WRAPPER_BLOCK_LINES)): the step removed or added other lines."
      check_card_field_list "$F"
    done
    fail_if_found '^        return pprint\.pformat\(self\.model_dump\(\)\)$' \
      "an unredacted wrapper to_str() survived in $PY_MODELS (lines above): extend the SC-1078 wrapper step (ADR-SDK-020 amendment)." \
      "$PY_MODELS"/*.py
    check_card_field_list "$PY_MODELS/credit_card.py" "$PY_MODELS/payment_method_response.py" "$PY_MODELS/list_transactions200_response_inner.py"
  fi
  if [ "$LANG_ID" = "typescript" ]; then
    # ADR-SDK-020 amendment of 2026-12-10 (SC-1078): the modelGeneric.mustache fork's
    # <Model>FromJSONTyped gives each response object a non-enumerable util.inspect method
    # that prints [scrubbed] for the card fields; its list must match CARD_FIELDS.
    check_card_field_list "$OUT_DIR/models/CreditCard.ts" "$OUT_DIR/models/PaymentMethodResponse.ts"
  fi
  if [ "$LANG_ID" = "go" ]; then
    # ADR-SDK-020 amendment of 2026-12-10 (SC-1078), decision 4: Go prints an optional
    # field (*string, NullableString) as a pointer address, never the value, so only the
    # two models whose card field is a plain string need a change: CreditCard.Number and
    # PaymentMethodRecacheRequestPaymentMethodCreditCard.VerificationValue. Go's text form
    # is fmt's default (no model defines String() or GoString()), and a template cannot
    # select models by name, so forking model.mustache would add both methods to every
    # model; the amendment makes this step an exception to the ADR-SDK-023 order for that
    # reason. Inside the pinned image it appends String() and GoString() to those two files
    # only: each formats a method-free copy (the generated _<Model> type) with the field
    # replaced by [scrubbed] when it is not empty. Value receivers, because
    # PaymentMethodRecacheRequest holds its payment method, and that its card, by value,
    # and fmt finds only value-receiver methods on a field held by value. Values, getters
    # and MarshalJSON are untouched. Generation fails if a file, its _<Model> type or the
    # plain string field is missing, or if either method already exists. It also checks the
    # premise for every CARD_FIELDS entry: each listed field must be a *string or
    # NullableString (printed as a pointer), or one of the two plain strings this step
    # redacts; any other type, or a listed field that became a plain string, fails generation
    # and needs an ADR-SDK-020 amendment, so a card value can never start printing silently.
    GO_REDACTED=" CreditCard.Number PaymentMethodRecacheRequestPaymentMethodCreditCard.VerificationValue "
    for ENTRY in $CARD_FIELDS; do
      MODEL="${ENTRY%%:*}"; F="$OUT_DIR/model_$(snake_case "$MODEL").go"
      [ -f "$F" ] || die "$F not found: a CARD_FIELDS model was renamed or removed; amend ADR-SDK-020 decision 3 and CARD_FIELDS."
      for NAME in $(tr ',' ' ' <<< "${ENTRY#*:}"); do
        GF="${NAME^}"
        TYPES=$(grep -E "^	$GF [^ ]+ \`json:\"$NAME[,\"]" "$F" | awk '{print $2}' || true)
        [ "$(printf '%s\n' "$TYPES" | grep -c .)" = "1" ] || die "$F declares the card field $GF (json $NAME) $(printf '%s\n' "$TYPES" | grep -c .) times, expected 1: the SC-1078 step cannot check its type (ADR-SDK-020 amendment)."
        case "$TYPES" in
          '*string'|NullableString) ;;
          string)
            case "$GO_REDACTED" in
              *" $MODEL.$GF "*) ;;
              *) die "$F: the card field $GF is now a plain string, which %v, %+v and %#v print in full; the SC-1078 step only redacts$GO_REDACTED(amend ADR-SDK-020 decision 4 and extend the step)." ;;
            esac ;;
          *) die "$F: the card field $GF has type $TYPES, which the SC-1078 step does not handle (ADR-SDK-020 amendment decision 4)." ;;
        esac
      done
    done
    for ENTRY in CreditCard:Number:model_credit_card.go \
                 PaymentMethodRecacheRequestPaymentMethodCreditCard:VerificationValue:model_payment_method_recache_request_payment_method_credit_card.go; do
      IFS=: read -r MODEL FIELD FILE <<< "$ENTRY"
      F="$OUT_DIR/$FILE"
      [ -f "$F" ] || die "$F not found: the SC-1078 step's Go target was renamed or removed (ADR-SDK-020 amendment)."
      N=$(count_matches "^type _$MODEL $MODEL$" "$F")
      [ "$N" = "1" ] || die "$F has no method-free type _$MODEL: the SC-1078 step cannot format a copy (ADR-SDK-020 amendment)."
      N=$(count_matches "^	$FIELD string \`" "$F")
      [ "$N" = "1" ] || die "$F has no plain string field $FIELD: the SC-1078 step's premise changed; re-read ADR-SDK-020 amendment decision 4."
      fail_if_found "^func \(o \*?$MODEL\) (String|GoString)\(\) string" "$F already defines String() or GoString() (lines above): the SC-1078 step would duplicate it." "$F"
      # shellcheck disable=SC2086  # DOCKER_USER intentionally word-splits
      printf '%s\n' \
        "// String prints the model for the %v, %+v and %s verbs with $FIELD replaced by" \
        "// [scrubbed] when it is set (ADR-SDK-020 amendment of 2026-12-10). It formats a" \
        "// method-free copy, so the value, its getters and MarshalJSON are unchanged. Added by" \
        "// the SC-1078 post-generation step in pipeline/generate.sh." \
        "func (o $MODEL) String() string {" \
        "	c := _$MODEL(o)" \
        "	if c.$FIELD != \"\" {" \
        "		c.$FIELD = \"[scrubbed]\"" \
        "	}" \
        "	return fmt.Sprintf(\"%+v\", c)" \
        "}" \
        "" \
        "// GoString prints the model for the %#v verb with $FIELD replaced by [scrubbed] when" \
        "// it is set (ADR-SDK-020 amendment of 2026-12-10), under the model's own type name." \
        "func (o $MODEL) GoString() string {" \
        "	c := _$MODEL(o)" \
        "	if c.$FIELD != \"\" {" \
        "		c.$FIELD = \"[scrubbed]\"" \
        "	}" \
        "	s := fmt.Sprintf(\"%#v\", c)" \
        "	const copyType = \"core._$MODEL\"" \
        "	if len(s) >= len(copyType) && s[:len(copyType)] == copyType {" \
        "		s = \"core.$MODEL\" + s[len(copyType):]" \
        "	}" \
        "	return s" \
        "}" \
        | docker run --rm -i $DOCKER_USER --entrypoint sh \
            -v "$HOST_REPO:/local" -w /local \
            "$IMAGE_REF" -c "cat >> '/local/$F'"
      N=$(count_matches "^func \(o $MODEL\) (String|GoString)\(\) string \{" "$F")
      [ "$N" = "2" ] || die "$F: the SC-1078 step did not append String() and GoString() (found $N)."
    done
  fi
  FILE_COUNT=$(find "$OUT_DIR" -type f | wc -l | tr -d ' ')
  echo "==> [$LANG_ID] done ($FILE_COUNT files)"
done

echo "==> Generation complete: $LANGS"
echo "    Regeneration diff = 'git status --porcelain -- languages/' (must be empty on a clean tree)."
