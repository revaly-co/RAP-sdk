

# RtnDataPartnerRiskData

Risk scores and trust signals from the producer. All fields optional.

## Properties

| Name | Type | Description | Notes |
|------------ | ------------- | ------------- | -------------|
|**transactionRiskScore** | **String** | The fraud prevention platform&#39;s evaluation of the transaction, in the platform&#39;s own scheme: a score or a short word such as Approve or Not Evaluated, sent as the platform returned it. |  [optional] |
|**isTrustedMidPartner** | **Boolean** | True if the producer is operating in Trusted MID capacity for this transaction. |  [optional] |
|**customerRiskScore** | **String** | Customer-level risk score. |  [optional] |
|**deviceRiskScore** | **String** | Device-level risk score. |  [optional] |
|**ipRiskScore** | **String** | IP address risk score. |  [optional] |
|**merchantRiskScore** | **String** | Merchant-level risk score. |  [optional] |



