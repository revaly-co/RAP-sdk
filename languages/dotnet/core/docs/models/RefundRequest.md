# Revaly.Sdk.Core.Model.RefundRequest
Request to refund a payment transaction

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**MerchantTransactionId** | **string** | Merchant-provided unique identifier for this refund transaction | 
**Amount** | **long** | Refund amount in smallest currency unit (e.g., cents for USD). If null or omitted, a full refund will be processed.  | [optional] 
**GatewayFields** | **Dictionary&lt;string, Object&gt;** | Gateway-specific fields for the refund. A refund uses one field, &#x60;adyen.merchantRefundReason&#x60;, which takes &#x60;FRAUD&#x60;, &#x60;CUSTOMER REQUEST&#x60;, &#x60;RETURN&#x60;, &#x60;DUPLICATE&#x60; or &#x60;OTHER&#x60;, exactly as written. Any other field or value is ignored, and the refund goes ahead without it. A later lookup of the refund does not return these fields.  | [optional] 

[[Back to Model list]](../../README.md#documentation-for-models) [[Back to API list]](../../README.md#documentation-for-api-endpoints) [[Back to README]](../../README.md)

