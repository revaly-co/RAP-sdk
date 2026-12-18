
# RefundRequest

Request to refund a payment transaction

## Properties

Name | Type
------------ | -------------
`merchantTransactionId` | string
`amount` | number
`gatewayFields` | { [key: string]: any; }

## Example

```typescript
import type { RefundRequest } from ''

// TODO: Update the object below with actual values
const example = {
  "merchantTransactionId": refund_order_12345,
  "amount": 1000,
  "gatewayFields": {"adyen":{"merchantRefundReason":"CUSTOMER REQUEST"}},
} satisfies RefundRequest

console.log(example)

// Convert the instance to a JSON string
const exampleJSON: string = JSON.stringify(example)
console.log(exampleJSON)

// Parse the JSON string back to an object
const exampleParsed = JSON.parse(exampleJSON) as RefundRequest
console.log(exampleParsed)
```

[[Back to top]](#) [[Back to API list]](../README.md#api-endpoints) [[Back to Model list]](../README.md#models) [[Back to README]](../README.md)


