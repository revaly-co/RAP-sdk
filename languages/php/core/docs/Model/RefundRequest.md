# RefundRequest

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**merchant_transaction_id** | **string** | Merchant-provided unique identifier for this refund transaction |
**amount** | **int** | Refund amount in smallest currency unit (e.g., cents for USD). If null or omitted, a full refund will be processed. | [optional]
**gateway_fields** | **array<string,mixed>** | Gateway-specific fields for the refund. A refund uses one field, &#x60;adyen.merchantRefundReason&#x60;, which takes &#x60;FRAUD&#x60;, &#x60;CUSTOMER REQUEST&#x60;, &#x60;RETURN&#x60;, &#x60;DUPLICATE&#x60; or &#x60;OTHER&#x60;, exactly as written. Any other field or value is ignored, and the refund goes ahead without it. A later lookup of the refund does not return these fields. | [optional]

[[Back to Model list]](../../README.md#models) [[Back to API list]](../../README.md#endpoints) [[Back to README]](../../README.md)
