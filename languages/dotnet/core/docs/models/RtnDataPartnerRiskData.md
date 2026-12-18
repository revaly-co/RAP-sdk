# Revaly.Sdk.Core.Model.RtnDataPartnerRiskData
Risk scores and trust signals from the producer. All fields optional.

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**TransactionRiskScore** | **string** | The fraud prevention platform&#39;s evaluation of the transaction, in the platform&#39;s own scheme: a score or a short word such as Approve or Not Evaluated, sent as the platform returned it. | [optional] 
**IsTrustedMidPartner** | **bool** | True if the producer is operating in Trusted MID capacity for this transaction. | [optional] 
**CustomerRiskScore** | **string** | Customer-level risk score. | [optional] 
**DeviceRiskScore** | **string** | Device-level risk score. | [optional] 
**IpRiskScore** | **string** | IP address risk score. | [optional] 
**MerchantRiskScore** | **string** | Merchant-level risk score. | [optional] 

[[Back to Model list]](../../README.md#documentation-for-models) [[Back to API list]](../../README.md#documentation-for-api-endpoints) [[Back to README]](../../README.md)

