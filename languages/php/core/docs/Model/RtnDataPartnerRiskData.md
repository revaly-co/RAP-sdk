# RtnDataPartnerRiskData

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**transaction_risk_score** | **string** | The fraud prevention platform&#39;s evaluation of the transaction, in the platform&#39;s own scheme: a score or a short word such as Approve or Not Evaluated, sent as the platform returned it. | [optional]
**is_trusted_mid_partner** | **bool** | True if the producer is operating in Trusted MID capacity for this transaction. | [optional]
**customer_risk_score** | **string** | Customer-level risk score. | [optional]
**device_risk_score** | **string** | Device-level risk score. | [optional]
**ip_risk_score** | **string** | IP address risk score. | [optional]
**merchant_risk_score** | **string** | Merchant-level risk score. | [optional]

[[Back to Model list]](../../README.md#models) [[Back to API list]](../../README.md#endpoints) [[Back to README]](../../README.md)
