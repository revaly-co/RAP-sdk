"""Empirical pins on generated-core behavior the runtime depends on.

anyOf wrappers (spec v2.4.0, SC-408 B4: the lookup unions switched
oneOf -> anyOf with branches ordered most-specific first): discrimination is
the STOCK anyOf template — ``from_json`` tries branches in declaration order
and pydantic enforces each branch's required members while ignoring unknown
fields, so binding is names-only and additive server-side schema evolution
keeps binding. No python template fork is needed for anyOf.

oneOf wrapper (spec v2.19.0, SC-409: each ``listTransactions`` item is a
flat ``TransactionListItem`` or a ``TransactionListPaymentMethodItem``): the
forked ``model_oneof.mustache`` discriminates it — strict names-and-aliases
pass first, then the recognized-field coverage tiebreak, so additive
server-side fields keep binding. The runtime keeps reading raw bodies
everywhere (repo rule 5) — these pins serve merchants calling the generated
lookups and list directly.
"""

from __future__ import annotations

import json
import pprint
import re
from datetime import datetime, timezone

import pytest
from pydantic import ValidationError

from revaly_sdk_core.models.credit_card import CreditCard
from revaly_sdk_core.models.error_response import ErrorResponse
from revaly_sdk_core.models.get_transaction_by_id200_response import (
    GetTransactionById200Response,
)
from revaly_sdk_core.models.get_transaction_by_merchant_transaction_id200_response import (
    GetTransactionByMerchantTransactionId200Response,
)
from revaly_sdk_core.models.list_transactions200_response_inner import (
    ListTransactions200ResponseInner,
)
from revaly_sdk_core.models.payment_method import PaymentMethod
from revaly_sdk_core.models.payment_method_recache_request import PaymentMethodRecacheRequest
from revaly_sdk_core.models.payment_method_recache_request_payment_method import (
    PaymentMethodRecacheRequestPaymentMethod,
)
from revaly_sdk_core.models.payment_method_recache_request_payment_method_credit_card import (
    PaymentMethodRecacheRequestPaymentMethodCreditCard,
)
from revaly_sdk_core.models.payment_method_response import PaymentMethodResponse
from revaly_sdk_core.models.payment_method_write_response import PaymentMethodWriteResponse
from revaly_sdk_core.models.payment_request import PaymentRequest
from revaly_sdk_core.models.pending_transaction_response import PendingTransactionResponse
from revaly_sdk_core.models.rtn_data import RtnData
from revaly_sdk_core.models.rtn_data_additional_transaction_data import (
    RtnDataAdditionalTransactionData,
)
from revaly_sdk_core.models.stored_credential import StoredCredential
from revaly_sdk_core.models.transaction_group_response import TransactionGroupResponse
from revaly_sdk_core.models.transaction_list_item import TransactionListItem
from revaly_sdk_core.models.transaction_list_payment_method import TransactionListPaymentMethod
from revaly_sdk_core.models.transaction_list_payment_method_item import (
    TransactionListPaymentMethodItem,
)
from revaly_sdk_core.models.transaction_response import TransactionResponse
from revaly_sdk.testing import synthetic_data

TERMINAL_BODY = synthetic_data.transaction(1)
GROUP_BODY = synthetic_data.transaction_group()
PENDING_BODY = synthetic_data.pending()

LIST_FLAT_ROW = {
    "transactionId": "t-1",
    "transactionDate": "2025-09-13T03:19:54.86Z",
    "transactionStatus": 1,
    "responseCode": "10000",
    "transactionType": "Charge",
    "amount": 2500,
    "currencyCode": "USD",
}
LIST_PAYMENT_METHOD_ROW = {
    "transaction": {
        "transactionId": "t-2",
        "transactionDate": "2025-12-02T14:44:42.209Z",
        "transactionStatus": 1,
        "message": "Succeeded!",
        "responseCode": "10000",
        "transactionType": "CreateCreditCard",
        "paymentMethod": {
            "paymentMethodId": "pm-1",
            "lastFourDigits": "1111",
            "firstSixDigits": "411111",
            "cardType": "VISA",
            "storageState": "Cached",
            "issuerIdentificationNumber": "41111111",
        },
    }
}


# ---- anyOf wrapper discrimination (stock template, ordered branches) ---------


def test_by_id_wrapper_binds_terminal():
    wrapper = GetTransactionById200Response.from_json(TERMINAL_BODY)
    assert isinstance(wrapper.actual_instance, TransactionResponse)
    assert wrapper.actual_instance.transaction_status == 1


def test_by_id_wrapper_binds_group():
    wrapper = GetTransactionById200Response.from_json(GROUP_BODY)
    assert isinstance(wrapper.actual_instance, TransactionGroupResponse)
    assert wrapper.actual_instance.transactions[0].transaction_status == 1


def test_by_merchant_wrapper_binds_terminal():
    wrapper = GetTransactionByMerchantTransactionId200Response.from_json(TERMINAL_BODY)
    assert isinstance(wrapper.actual_instance, TransactionResponse)


def test_by_merchant_wrapper_binds_group():
    wrapper = GetTransactionByMerchantTransactionId200Response.from_json(GROUP_BODY)
    assert isinstance(wrapper.actual_instance, TransactionGroupResponse)


def test_by_merchant_wrapper_binds_pending():
    wrapper = GetTransactionByMerchantTransactionId200Response.from_json(PENDING_BODY)
    assert isinstance(wrapper.actual_instance, PendingTransactionResponse)
    assert wrapper.actual_instance.state == "pending"


@pytest.mark.parametrize(
    "wrapper_cls",
    [GetTransactionById200Response, GetTransactionByMerchantTransactionId200Response],
    ids=["by_id", "by_merchant"],
)
def test_wrappers_bind_additive_terminal(wrapper_cls):
    # A server newer than the pinned spec (additive top-level field) must keep
    # binding: pydantic ignores unknown fields, and the narrower branches still
    # reject the body by their missing required members (names only).
    body = json.dumps(
        {**synthetic_data.transaction_dict(1), "settlementBatchId": "batch_synthetic_01"}
    )
    wrapper = wrapper_cls.from_json(body)
    assert isinstance(wrapper.actual_instance, TransactionResponse)


def test_additive_field_still_binds_pending():
    # The additive-evolution hazard on the pending branch (one new platform
    # field re-binding a pending body as a terminal transaction) cannot occur:
    # pydantic ignores the unknown field and pending still matches first.
    body = json.dumps({**json.loads(PENDING_BODY), "reservationExpiresAt": "2026-08-01T00:00:00Z"})
    wrapper = GetTransactionByMerchantTransactionId200Response.from_json(body)
    assert isinstance(wrapper.actual_instance, PendingTransactionResponse)


def test_nested_additive_field_still_binds_group():
    body = json.loads(GROUP_BODY)
    body["transactions"][0]["settlementBatchId"] = "batch_synthetic_01"
    wrapper = GetTransactionByMerchantTransactionId200Response.from_json(json.dumps(body))
    assert isinstance(wrapper.actual_instance, TransactionGroupResponse)


@pytest.mark.parametrize(
    "wrapper_cls",
    [GetTransactionById200Response, GetTransactionByMerchantTransactionId200Response],
    ids=["by_id", "by_merchant"],
)
def test_empty_object_binds_terminal_branch(wrapper_cls):
    # Pinned stock-anyOf behavior (changed from the oneOf-fork era, which
    # raised): an empty object carries neither `transactions` nor `state`, so
    # per the documented discriminators it IS a single TransactionResponse —
    # the all-optional terminal branch binds. Does not occur on the wire.
    wrapper = wrapper_cls.from_json("{}")
    assert isinstance(wrapper.actual_instance, TransactionResponse)


def test_wrapper_discriminates_raw_dict_via_from_dict():
    # The wire path (from_json / from_dict) discriminates raw payloads; direct
    # actual_instance assignment accepts constructed model instances only
    # (pinned below) — that is the stock anyOf construction surface.
    terminal = GetTransactionById200Response.from_dict(json.loads(TERMINAL_BODY))
    assert isinstance(terminal.actual_instance, TransactionResponse)
    group = GetTransactionById200Response.from_dict(json.loads(GROUP_BODY))
    assert isinstance(group.actual_instance, TransactionGroupResponse)
    pending = GetTransactionByMerchantTransactionId200Response.from_dict(json.loads(PENDING_BODY))
    assert isinstance(pending.actual_instance, PendingTransactionResponse)


def test_wrapper_rejects_raw_dict_on_direct_assignment():
    # Pinned stock-anyOf behavior (changed from the oneOf-fork era, which
    # discriminated dicts on assignment): actual_instance takes model
    # instances; a raw dict raises instead of silently union-coercing.
    with pytest.raises(ValidationError):
        GetTransactionById200Response(actual_instance=json.loads(TERMINAL_BODY))


def test_wrapper_validator_instance_passthrough():
    transaction = TransactionResponse.from_json(TERMINAL_BODY)
    wrapper = GetTransactionById200Response(actual_instance=transaction)
    assert wrapper.actual_instance is transaction


def test_branch_models_bind_directly_from_raw():
    # The raw-read path the runtime actually uses (repo rule 5) stays valid.
    transaction = TransactionResponse.from_json(TERMINAL_BODY)
    assert transaction.transaction_status == 1
    assert transaction.merchant_transaction_id == synthetic_data.DEFAULT_MERCHANT_TRANSACTION_ID


# ---- oneOf list-row wrapper (spec v2.19.0: forked model_oneof template) ------


def test_list_row_wrapper_binds_flat_item():
    wrapper = ListTransactions200ResponseInner.from_json(json.dumps(LIST_FLAT_ROW))
    assert isinstance(wrapper.actual_instance, TransactionListItem)
    row = wrapper.actual_instance
    assert row.transaction_id == "t-1"
    assert row.transaction_date == datetime(2025, 9, 13, 3, 19, 54, 860000, tzinfo=timezone.utc)
    assert row.transaction_status == 1
    assert row.response_code == "10000"
    assert row.transaction_type == "Charge"
    assert row.amount == 2500
    assert row.currency_code == "USD"


def test_list_row_wrapper_binds_payment_method_item():
    # The flat branch lenient-matches this body too (its one required member,
    # transactionId, is nullable and from_dict passes it as None); the strict
    # names pass picks the branch that recognizes `transaction`.
    wrapper = ListTransactions200ResponseInner.from_json(json.dumps(LIST_PAYMENT_METHOD_ROW))
    assert isinstance(wrapper.actual_instance, TransactionListPaymentMethodItem)
    transaction = wrapper.actual_instance.transaction
    assert transaction.transaction_id == "t-2"
    assert transaction.transaction_type == "CreateCreditCard"
    assert transaction.payment_method is not None
    assert transaction.payment_method.last_four_digits == "1111"


@pytest.mark.parametrize(
    ("row", "branch_cls"),
    [
        (LIST_FLAT_ROW, TransactionListItem),
        (LIST_PAYMENT_METHOD_ROW, TransactionListPaymentMethodItem),
    ],
    ids=["flat", "payment_method"],
)
def test_list_row_wrapper_binds_additive_row(row, branch_cls):
    # A server newer than the pinned spec (additive top-level field) must keep
    # binding. A flat row binds by elimination (the payment-method branch requires
    # `transaction`); a payment-method row lenient-matches both branches, neither
    # strict-matches the unknown name, and the coverage tiebreak decides (names only).
    body = json.dumps({**row, "futureAdditiveField": "x"})
    wrapper = ListTransactions200ResponseInner.from_json(body)
    assert isinstance(wrapper.actual_instance, branch_cls)


def test_list_transactions_call_decodes_each_row_branch(mock_transport, client):
    mock_transport.list_transactions().returns(
        200, json.dumps([LIST_FLAT_ROW, LIST_PAYMENT_METHOD_ROW])
    )
    rows = client.transactions.list_transactions()
    assert [type(row.actual_instance) for row in rows] == [
        TransactionListItem,
        TransactionListPaymentMethodItem,
    ]


def test_list_row_wrapper_binds_malformed_payment_method_row_as_empty_flat_item():
    # KNOWN EDGE, pinned so a fork revision flips it deliberately (precedent:
    # ADR-SDK-034 §3). A payment-method row whose card digits break their
    # pattern fails the payment-method branch; the flat branch lenient-matches
    # any object (its one required member is nullable), and the fork binds a
    # single lenient match without the strict/coverage pass — so the row comes
    # back as an EMPTY TransactionListItem, not an error. PHP raises here
    # instead; .NET, Go, Java and TypeScript return the payment-method row
    # with the value as sent. Backbone normalizes the digits before it stores a
    # row (ADR 021, SC-879), so only a row stored before 2026-11-05 can do this.
    row = json.loads(json.dumps(LIST_PAYMENT_METHOD_ROW))
    row["transaction"]["paymentMethod"]["lastFourDigits"] = ""
    wrapper = ListTransactions200ResponseInner.from_json(json.dumps(row))
    assert isinstance(wrapper.actual_instance, TransactionListItem)
    assert wrapper.actual_instance.transaction_id is None


# ---- §A3: closed standalone enums on response models -------------------------


def test_unknown_reason_type_on_response_raises_validation_error():
    # Pinned: pydantic rejects unknown wire values for the closed
    # StoredCredentialReasonType enum on a RESPONSE model. The runtime contains
    # this as OutcomeUnknown post-dispatch (see test_classification).
    with pytest.raises(ValidationError):
        TransactionResponse.from_json('{"storedCredential": {"reasonType": "future_reason_v9"}}')


def test_known_reason_type_binds():
    transaction = TransactionResponse.from_json('{"storedCredential": {"reasonType": "recurring"}}')
    assert transaction.stored_credential is not None
    assert transaction.stored_credential.reason_type == "recurring"


# ---- ErrorResponse.code: open vocabulary (ADR-SDK-023 generation override) ---


def test_unknown_error_code_passes_through_verbatim():
    error = ErrorResponse.from_json('{"error": "boom", "code": "totally_new_code_v9"}')
    assert error.code == "totally_new_code_v9"


def test_not_processed_code_accessible():
    error = ErrorResponse.from_json('{"error": "breaker open", "code": "not_processed"}')
    assert error.code == "not_processed"


def test_absent_code_is_none():
    assert ErrorResponse.from_json('{"error": "plain 4xx"}').code is None


# ---- serialization of unset optionals ----------------------------------------


def test_unset_optionals_are_omitted():
    # The dotnet optional-enum serialization trap is ABSENT in the python core.
    assert json.loads(StoredCredential().to_json()) == {}


def test_explicit_none_on_nullable_field_is_kept():
    assert json.loads(StoredCredential(reason_type=None).to_json()) == {"reasonType": None}


def test_payment_request_requires_amount_and_merchant_transaction_id():
    required = {name for name, field in PaymentRequest.model_fields.items() if field.is_required()}
    assert required == {"amount", "merchant_transaction_id"}


def test_merchant_transaction_id_over_100_is_left_to_the_platform():
    # ADR-SDK-034 (SC-886): the spec bound (100) is the platform's to enforce; the model
    # no longer refuses a longer value before sending.
    request = PaymentRequest(amount=1, merchant_transaction_id="x" * 101)
    assert json.loads(request.to_json())["merchantTransactionId"] == "x" * 101


# ---- text forms redact card fields (ADR-SDK-020 amendment of 2026-12-10, SC-1078) ----
#
# repr() and str() leave every listed card field out (repr=False, the post-generation step in
# pipeline/generate.sh); to_str() prints [scrubbed] in its place (the model_generic.mustache
# fork). model_dump(), to_dict() and to_json() keep every value. SYNTHETIC values only
# (ADR-SDK-020): the spec's example replacement number, the documentation test number, and
# stand-ins for the masked response values.

REPLACEMENT_CARD_NUMBER = "1078107910781079"
CARD_NUMBER = "4242424242424242"
CARD_CVV = "737"
MASKED_CARD_NUMBER = "XXXXXXXXXXXX4242"
MASKED_CVV = "***"
SCRUBBED = "[scrubbed]"


def _charge_response_body() -> str:
    body = synthetic_data.transaction_dict(1)
    body["paymentMethod"] = {
        "creditCardNumber": MASKED_CARD_NUMBER,
        "replacementCardNumber": REPLACEMENT_CARD_NUMBER,
        "cvv": MASKED_CVV,
        "cardReplaced": True,
        "expiryMonth": "12",
        "expiryYear": "2031",
        "lastFourDigits": "1079",
    }
    return json.dumps(body)


def _credit_card() -> CreditCard:
    return CreditCard(
        number=CARD_NUMBER,
        card_verification_code=CARD_CVV,
        expiry_month="12",
        expiry_year="2030",
    )


def _recache_card() -> PaymentMethodRecacheRequestPaymentMethodCreditCard:
    return PaymentMethodRecacheRequestPaymentMethodCreditCard(verification_value=CARD_CVV)


def _rtn_additional() -> RtnDataAdditionalTransactionData:
    return RtnDataAdditionalTransactionData(full_pan=CARD_NUMBER)


RESPONSE_CARD_FIELDS = {
    "creditCardNumber": ("credit_card_number", MASKED_CARD_NUMBER),
    "replacementCardNumber": ("replacement_card_number", REPLACEMENT_CARD_NUMBER),
    "cvv": ("cvv", MASKED_CVV),
}
CREDIT_CARD_FIELDS = {
    "number": ("number", CARD_NUMBER),
    "cardVerificationCode": ("card_verification_code", CARD_CVV),
}

# (builder, {JSON name: (python name, value)}): every model the amendment lists, on its own
# and nested in the parent a caller prints.
CARD_FIELD_CASES = [
    pytest.param(
        lambda: PaymentMethodResponse.from_json(
            json.dumps(json.loads(_charge_response_body())["paymentMethod"])
        ),
        RESPONSE_CARD_FIELDS,
        id="PaymentMethodResponse",
    ),
    pytest.param(
        lambda: TransactionResponse.from_json(_charge_response_body()),
        RESPONSE_CARD_FIELDS,
        id="TransactionResponse-nested",
    ),
    pytest.param(
        lambda: PaymentMethodWriteResponse(
            credit_card_number=MASKED_CARD_NUMBER, cvv=MASKED_CVV, last_four_digits="4242"
        ),
        {
            "creditCardNumber": ("credit_card_number", MASKED_CARD_NUMBER),
            "cvv": ("cvv", MASKED_CVV),
        },
        id="PaymentMethodWriteResponse",
    ),
    pytest.param(
        lambda: TransactionListPaymentMethod(credit_card_number=MASKED_CARD_NUMBER),
        {"creditCardNumber": ("credit_card_number", MASKED_CARD_NUMBER)},
        id="TransactionListPaymentMethod",
    ),
    pytest.param(_credit_card, CREDIT_CARD_FIELDS, id="CreditCard"),
    pytest.param(
        lambda: PaymentRequest(
            amount=2500,
            merchant_transaction_id="mtx_synthetic_0001",
            currency="USD",
            payment_method=PaymentMethod(first_name="Synthetic", credit_card=_credit_card()),
        ),
        CREDIT_CARD_FIELDS,
        id="PaymentRequest-nested-CreditCard",
    ),
    pytest.param(
        _recache_card,
        {"verificationValue": ("verification_value", CARD_CVV)},
        id="PaymentMethodRecacheRequestPaymentMethodCreditCard",
    ),
    pytest.param(
        lambda: PaymentMethodRecacheRequest(
            payment_method=PaymentMethodRecacheRequestPaymentMethod(credit_card=_recache_card())
        ),
        {"verificationValue": ("verification_value", CARD_CVV)},
        id="PaymentMethodRecacheRequest-nested",
    ),
    pytest.param(
        _rtn_additional,
        {"fullPan": ("full_pan", CARD_NUMBER)},
        id="RtnDataAdditionalTransactionData",
    ),
    pytest.param(
        lambda: PaymentRequest(
            amount=2500,
            merchant_transaction_id="mtx_synthetic_0001",
            rtn_data=RtnData(additional_transaction_data=_rtn_additional()),
        ),
        {"fullPan": ("full_pan", CARD_NUMBER)},
        id="PaymentRequest-nested-RtnData",
    ),
]


def _scrubbed_dump(value):
    """What to_str() must print: the alias dump with each listed field that holds a value
    replaced, and every other entry exactly as model_dump(by_alias=True) gives it."""
    names = {"number", "cardVerificationCode", "verificationValue", "fullPan"}
    names |= {"creditCardNumber", "replacementCardNumber", "cvv"}
    if isinstance(value, dict):
        return {
            key: SCRUBBED if key in names and item is not None else _scrubbed_dump(item)
            for key, item in value.items()
        }
    if isinstance(value, list):
        return [_scrubbed_dump(item) for item in value]
    return value


@pytest.mark.parametrize("build, fields", CARD_FIELD_CASES)
def test_repr_and_str_leave_card_fields_out(build, fields):
    model = build()
    assert repr(model).startswith(f"{type(model).__name__}(")
    for text in (repr(model), str(model)):
        for python_name, value in fields.values():
            assert value not in text
            assert re.search(rf"\b{python_name}=", text) is None


@pytest.mark.parametrize("build, fields", CARD_FIELD_CASES)
def test_to_str_prints_scrubbed_in_place_of_card_values(build, fields):
    model = build()
    text = model.to_str()
    for json_name, (_, value) in fields.items():
        assert value not in text
        assert f"'{json_name}': '{SCRUBBED}'" in text
    # Every other entry prints as it did before the amendment.
    assert text == pprint.pformat(_scrubbed_dump(model.model_dump(by_alias=True)))


@pytest.mark.parametrize("build, fields", CARD_FIELD_CASES)
def test_json_forms_keep_card_values(build, fields):
    model = build()
    dumped = json.dumps(model.model_dump(by_alias=True), default=str)
    as_dict = json.dumps(model.to_dict(), default=str)
    as_json = model.to_json()
    for text in (dumped, as_dict, as_json):
        assert SCRUBBED not in text
        for _, value in fields.values():
            assert json.dumps(value) in text
    # A JSON round trip reads back every value that was set. (from_json marks absent nullable
    # fields as set, so the second to_json() also writes their nulls: generator behaviour
    # outside this amendment, so the comparison is on values, not on the JSON text.)
    round_trip = type(model).from_json(as_json)
    assert round_trip == model
    assert round_trip.model_dump() == model.model_dump()
    for _, value in fields.values():
        assert json.dumps(value) in round_trip.to_json()


def test_returned_replacement_card_number_is_readable_in_code():
    payment_method = TransactionResponse.from_json(_charge_response_body()).payment_method
    assert payment_method is not None
    assert payment_method.replacement_card_number == REPLACEMENT_CARD_NUMBER
    assert payment_method.credit_card_number == MASKED_CARD_NUMBER
    assert payment_method.cvv == MASKED_CVV


@pytest.mark.parametrize(
    "model",
    [
        pytest.param(PaymentMethodResponse(last_four_digits="4242"), id="absent"),
        pytest.param(
            PaymentMethodResponse(credit_card_number=None, cvv=None, last_four_digits="4242"),
            id="explicit-none",
        ),
    ],
)
def test_to_str_prints_absent_or_none_card_fields_as_today(model):
    text = model.to_str()
    assert SCRUBBED not in text
    assert text == pprint.pformat(model.model_dump(by_alias=True))
    for json_name in RESPONSE_CARD_FIELDS:
        assert f"'{json_name}': None" in text
    # repr() and str() leave a listed field out whether or not it is set (decision 4).
    for text in (repr(model), str(model)):
        for python_name, _ in RESPONSE_CARD_FIELDS.values():
            assert re.search(rf"\b{python_name}=", text) is None
        assert "last_four_digits='4242'" in text


def test_to_str_prints_none_for_an_explicit_null_card_verification_code():
    card = CreditCard(
        number=CARD_NUMBER, card_verification_code=None, expiry_month="12", expiry_year="2030"
    )
    text = card.to_str()
    assert "'cardVerificationCode': None" in text
    assert f"'number': '{SCRUBBED}'" in text
    assert json.loads(card.to_json()) == {
        "number": CARD_NUMBER,
        "cardVerificationCode": None,
        "expiryMonth": "12",
        "expiryYear": "2030",
    }


# ---- union wrappers: to_str() redacts too (ADR-SDK-020 amendment of 2026-12-10, SC-1078) ----
#
# The lookup anyOf wrappers and the listTransactions oneOf row print model_dump(), keyed by
# python field names, so their to_str() matches the JSON names and their snake_case forms.


def _snake(name: str) -> str:
    return re.sub(r"(?<!^)(?=[A-Z])", "_", name).lower()


def _lookup_body(**payment_method) -> str:
    body = synthetic_data.transaction_dict(1)
    body["paymentMethod"] = payment_method
    return json.dumps(body)


WRAPPER_RESPONSE_FIELDS = {
    "creditCardNumber": MASKED_CARD_NUMBER,
    "cvv": MASKED_CVV,
    "replacementCardNumber": REPLACEMENT_CARD_NUMBER,
}

# (wrapper class, body, {JSON name: value}, branch the body binds)
WRAPPER_CASES = [
    pytest.param(
        GetTransactionById200Response,
        _lookup_body(lastFourDigits="1079", **WRAPPER_RESPONSE_FIELDS),
        WRAPPER_RESPONSE_FIELDS,
        TransactionResponse,
        id="GetTransactionById200Response",
    ),
    pytest.param(
        GetTransactionByMerchantTransactionId200Response,
        _lookup_body(lastFourDigits="1079", **WRAPPER_RESPONSE_FIELDS),
        WRAPPER_RESPONSE_FIELDS,
        TransactionResponse,
        id="GetTransactionByMerchantTransactionId200Response",
    ),
    pytest.param(
        ListTransactions200ResponseInner,
        json.dumps(
            {
                **LIST_FLAT_ROW,
                "paymentMethod": {
                    "creditCardNumber": MASKED_CARD_NUMBER,
                    "cvv": MASKED_CVV,
                    "lastFourDigits": "1079",
                },
            }
        ),
        {"creditCardNumber": MASKED_CARD_NUMBER, "cvv": MASKED_CVV},
        TransactionListItem,
        id="ListTransactions200ResponseInner-flat",
    ),
    pytest.param(
        ListTransactions200ResponseInner,
        json.dumps(
            {
                "transaction": {
                    **LIST_PAYMENT_METHOD_ROW["transaction"],
                    "paymentMethod": {
                        **LIST_PAYMENT_METHOD_ROW["transaction"]["paymentMethod"],
                        "creditCardNumber": MASKED_CARD_NUMBER,
                        "lastFourDigits": "1079",
                    },
                }
            }
        ),
        {"creditCardNumber": MASKED_CARD_NUMBER},
        TransactionListPaymentMethodItem,
        id="ListTransactions200ResponseInner-payment-method",
    ),
]


def _scrubbed_wrapper_dump(value):
    """What a wrapper's to_str() must print: model_dump() with each listed field (by JSON
    name or snake_case name) that holds a value replaced, every other entry as dumped."""
    names = {"number", "cardVerificationCode", "verificationValue", "fullPan"}
    names |= {"creditCardNumber", "replacementCardNumber", "cvv"}
    names |= {_snake(name) for name in names}
    if isinstance(value, dict):
        return {
            key: SCRUBBED if key in names and item is not None else _scrubbed_wrapper_dump(item)
            for key, item in value.items()
        }
    if isinstance(value, list):
        return [_scrubbed_wrapper_dump(item) for item in value]
    return value


@pytest.mark.parametrize("wrapper_cls, body, fields, branch_cls", WRAPPER_CASES)
def test_wrapper_to_str_prints_scrubbed_in_place_of_card_values(
    wrapper_cls, body, fields, branch_cls
):
    wrapper = wrapper_cls.from_json(body)
    assert isinstance(wrapper.actual_instance, branch_cls)
    text = wrapper.to_str()
    for json_name, value in fields.items():
        assert value not in text
        assert f"'{_snake(json_name)}': '{SCRUBBED}'" in text
    # Every other field prints as it did before the amendment.
    assert "'last_four_digits': '1079'" in text
    assert text == pprint.pformat(_scrubbed_wrapper_dump(wrapper.model_dump()))


@pytest.mark.parametrize("wrapper_cls, body, fields, branch_cls", WRAPPER_CASES)
def test_wrapper_repr_and_str_leave_card_fields_out(wrapper_cls, body, fields, branch_cls):
    wrapper = wrapper_cls.from_json(body)
    for text in (repr(wrapper), str(wrapper)):
        for json_name, value in fields.items():
            assert value not in text
            assert re.search(rf"\b{_snake(json_name)}=", text) is None
        assert "last_four_digits='1079'" in text


@pytest.mark.parametrize("wrapper_cls, body, fields, branch_cls", WRAPPER_CASES)
def test_wrapper_json_forms_keep_card_values(wrapper_cls, body, fields, branch_cls):
    wrapper = wrapper_cls.from_json(body)
    for text in (wrapper.to_json(), json.dumps(wrapper.to_dict(), default=str)):
        assert SCRUBBED not in text
        for value in fields.values():
            assert json.dumps(value) in text


@pytest.mark.parametrize(
    "wrapper_cls",
    [GetTransactionById200Response, GetTransactionByMerchantTransactionId200Response],
)
def test_wrapper_to_str_prints_none_card_fields_as_today(wrapper_cls):
    wrapper = wrapper_cls.from_json(_lookup_body(creditCardNumber=None, lastFourDigits="4242"))
    text = wrapper.to_str()
    assert SCRUBBED not in text
    assert text == pprint.pformat(wrapper.model_dump())
    assert "'credit_card_number': None" in text
    assert "'last_four_digits': '4242'" in text
