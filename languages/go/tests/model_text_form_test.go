// ADR-SDK-020 amendment of 2026-12-10 (SC-1078), decision 7, for Go: a model's text
// form never prints a card field's value. Go prints an optional field (*string,
// NullableString) as a pointer address, so only the two plain-string card fields
// need String() and GoString() (CreditCard.Number and
// PaymentMethodRecacheRequestPaymentMethodCreditCard.VerificationValue, appended by
// the SC-1078 post-generation step). The JSON form keeps every value. Synthetic
// values only.
package tests

import (
	"encoding/json"
	"fmt"
	"strings"
	"testing"

	revaly "github.com/revaly-co/rap-sdk/languages/go"
	core "github.com/revaly-co/rap-sdk/languages/go/core"
)

const (
	textFormPAN         = "4242424242424242"
	textFormCVV         = "737"
	textFormReplacement = "1078107910781079"
	textFormMaskedPAN   = "****-****-****-4242"
	textFormMaskedCVV   = "***"
	scrubbedToken       = "[scrubbed]"
)

var textVerbs = []string{"%v", "%+v", "%#v"}

// assertTextForms formats value with %v, %+v and %#v and checks that no secret appears
// and, when wantScrubbed, that each form carries the scrub token.
func assertTextForms(t *testing.T, label string, value any, wantScrubbed bool, secrets ...string) {
	t.Helper()
	for _, verb := range textVerbs {
		out := fmt.Sprintf(verb, value)
		for _, secret := range secrets {
			if strings.Contains(out, secret) {
				t.Errorf("%s %s prints the card value %q:\n%s", label, verb, secret, out)
			}
		}
		if wantScrubbed && !strings.Contains(out, scrubbedToken) {
			t.Errorf("%s %s does not print %s:\n%s", label, verb, scrubbedToken, out)
		}
	}
}

func textFormCard() *revaly.CreditCard {
	card := revaly.NewCreditCard(textFormPAN, "12", "2030")
	card.SetCardVerificationCode(textFormCVV)
	return card
}

func TestTextFormCreditCardScrubsNumber(t *testing.T) {
	card := textFormCard()
	assertTextForms(t, "CreditCard", *card, true, textFormPAN, textFormCVV)
	assertTextForms(t, "*CreditCard", card, true, textFormPAN, textFormCVV)

	// %#v names the model's own type, not the method-free copy it formats.
	goSyntax := fmt.Sprintf("%#v", *card)
	if !strings.HasPrefix(goSyntax, "core.CreditCard{") || strings.Contains(goSyntax, "_CreditCard") {
		t.Errorf("CreditCard %%#v = %s, want the core.CreditCard type name", goSyntax)
	}
	// Every other field still prints as today.
	if out := fmt.Sprintf("%+v", *card); !strings.Contains(out, "ExpiryMonth:12") || !strings.Contains(out, "ExpiryYear:2030") {
		t.Errorf("CreditCard %%+v lost a non-card field: %s", out)
	}
	// The value itself is unchanged.
	if card.GetNumber() != textFormPAN {
		t.Errorf("GetNumber() = %q, want the value that was set", card.GetNumber())
	}
}

func TestTextFormPaymentRequestNeverPrintsTheCard(t *testing.T) {
	method := core.NewPaymentMethod()
	method.SetCreditCard(*textFormCard())
	// PaymentMethod holds its card by pointer: fmt reaches the card's String() and
	// GoString() through the pointer's method set.
	assertTextForms(t, "PaymentMethod", *method, true, textFormPAN, textFormCVV)

	request := revaly.NewPaymentRequest(1099, "mock-mtx-text-1")
	request.SetPaymentMethod(*method)
	// PaymentRequest holds its payment method by pointer, which prints as an address.
	assertTextForms(t, "PaymentRequest", *request, false, textFormPAN, textFormCVV)
	assertTextForms(t, "*PaymentRequest", request, false, textFormPAN, textFormCVV)
}

func TestTextFormRecacheRequestScrubsVerificationValueHeldByValue(t *testing.T) {
	card := core.NewPaymentMethodRecacheRequestPaymentMethodCreditCard(textFormCVV)
	assertTextForms(t, "PaymentMethodRecacheRequestPaymentMethodCreditCard", *card, true, textFormCVV)
	goSyntax := fmt.Sprintf("%#v", *card)
	if !strings.HasPrefix(goSyntax, "core.PaymentMethodRecacheRequestPaymentMethodCreditCard{") {
		t.Errorf("%%#v = %s, want the model's own type name", goSyntax)
	}

	// The request holds its payment method, and that its card, by value.
	request := core.NewPaymentMethodRecacheRequest(*core.NewPaymentMethodRecacheRequestPaymentMethod(*card))
	assertTextForms(t, "PaymentMethodRecacheRequest", *request, true, textFormCVV)
	assertTextForms(t, "*PaymentMethodRecacheRequest", request, true, textFormCVV)
}

func TestTextFormEmptyPlainCardFieldsPrintAsToday(t *testing.T) {
	card := revaly.NewCreditCard("", "12", "2030")
	recache := core.NewPaymentMethodRecacheRequestPaymentMethodCreditCard("")
	for label, value := range map[string]any{"CreditCard": *card, "PaymentMethodRecacheRequestPaymentMethodCreditCard": *recache} {
		for _, verb := range textVerbs {
			if out := fmt.Sprintf(verb, value); strings.Contains(out, scrubbedToken) {
				t.Errorf("%s %s with an empty card field prints %s: %s", label, verb, scrubbedToken, out)
			}
		}
	}
	if out := fmt.Sprintf("%+v", *card); !strings.Contains(out, "Number: ") {
		t.Errorf("CreditCard %%+v with an empty Number = %s, want the empty field shown", out)
	}
	if out := fmt.Sprintf("%#v", *recache); !strings.Contains(out, `VerificationValue:""`) {
		t.Errorf("%%#v with an empty VerificationValue = %s, want it shown empty", out)
	}
}

func textFormPaymentMethodResponse() *core.PaymentMethodResponse {
	method := core.NewPaymentMethodResponse()
	method.SetReplacementCardNumber(textFormReplacement)
	method.SetCreditCardNumber(textFormMaskedPAN)
	method.SetCvv(textFormMaskedCVV)
	method.SetCardReplaced(true)
	return method
}

func TestTextFormPaymentMethodResponseNeverPrintsCardFields(t *testing.T) {
	method := textFormPaymentMethodResponse()
	// Optional fields print as pointer addresses, never the value.
	assertTextForms(t, "PaymentMethodResponse", *method, false, textFormReplacement, textFormMaskedPAN, textFormMaskedCVV)
	assertTextForms(t, "*PaymentMethodResponse", method, false, textFormReplacement, textFormMaskedPAN, textFormMaskedCVV)

	transaction := core.NewTransactionResponse()
	transaction.SetPaymentMethod(*method)
	assertTextForms(t, "TransactionResponse", *transaction, false, textFormReplacement, textFormMaskedPAN, textFormMaskedCVV)
	assertTextForms(t, "*TransactionResponse", transaction, false, textFormReplacement, textFormMaskedPAN, textFormMaskedCVV)
}

func TestJSONFormKeepsCardValues(t *testing.T) {
	method := core.NewPaymentMethod()
	method.SetCreditCard(*textFormCard())
	request := revaly.NewPaymentRequest(1099, "mock-mtx-text-2")
	request.SetPaymentMethod(*method)
	body, err := json.Marshal(request)
	if err != nil {
		t.Fatalf("marshal PaymentRequest: %v", err)
	}
	for _, want := range []string{`"number":"` + textFormPAN + `"`, `"cardVerificationCode":"` + textFormCVV + `"`} {
		if !strings.Contains(string(body), want) {
			t.Errorf("PaymentRequest JSON lacks %s: %s", want, body)
		}
	}
	var decoded core.PaymentRequest
	if err := json.Unmarshal(body, &decoded); err != nil {
		t.Fatalf("unmarshal PaymentRequest: %v", err)
	}
	if got := decoded.GetPaymentMethod().CreditCard.GetNumber(); got != textFormPAN {
		t.Errorf("round-tripped Number = %q, want %q", got, textFormPAN)
	}
	if got := decoded.GetPaymentMethod().CreditCard.GetCardVerificationCode(); got != textFormCVV {
		t.Errorf("round-tripped CardVerificationCode = %q, want %q", got, textFormCVV)
	}

	recache := core.NewPaymentMethodRecacheRequest(*core.NewPaymentMethodRecacheRequestPaymentMethod(
		*core.NewPaymentMethodRecacheRequestPaymentMethodCreditCard(textFormCVV)))
	body, err = json.Marshal(recache)
	if err != nil {
		t.Fatalf("marshal PaymentMethodRecacheRequest: %v", err)
	}
	if want := `"verificationValue":"` + textFormCVV + `"`; !strings.Contains(string(body), want) {
		t.Errorf("PaymentMethodRecacheRequest JSON lacks %s: %s", want, body)
	}
	var decodedRecache core.PaymentMethodRecacheRequest
	if err := json.Unmarshal(body, &decodedRecache); err != nil {
		t.Fatalf("unmarshal PaymentMethodRecacheRequest: %v", err)
	}
	if got := decodedRecache.PaymentMethod.CreditCard.GetVerificationValue(); got != textFormCVV {
		t.Errorf("round-tripped VerificationValue = %q, want %q", got, textFormCVV)
	}

	transaction := core.NewTransactionResponse()
	transaction.SetPaymentMethod(*textFormPaymentMethodResponse())
	body, err = json.Marshal(transaction)
	if err != nil {
		t.Fatalf("marshal TransactionResponse: %v", err)
	}
	for _, want := range []string{
		`"replacementCardNumber":"` + textFormReplacement + `"`,
		`"creditCardNumber":"` + textFormMaskedPAN + `"`,
		`"cvv":"` + textFormMaskedCVV + `"`,
	} {
		if !strings.Contains(string(body), want) {
			t.Errorf("TransactionResponse JSON lacks %s: %s", want, body)
		}
	}
	var decodedTransaction core.TransactionResponse
	if err := json.Unmarshal(body, &decodedTransaction); err != nil {
		t.Fatalf("unmarshal TransactionResponse: %v", err)
	}
	paymentMethod := decodedTransaction.GetPaymentMethod()
	if got := paymentMethod.GetReplacementCardNumber(); got != textFormReplacement {
		t.Errorf("round-tripped ReplacementCardNumber = %q, want %q", got, textFormReplacement)
	}
	if got := paymentMethod.GetCreditCardNumber(); got != textFormMaskedPAN {
		t.Errorf("round-tripped CreditCardNumber = %q, want %q", got, textFormMaskedPAN)
	}
	if got := paymentMethod.GetCvv(); got != textFormMaskedCVV {
		t.Errorf("round-tripped Cvv = %q, want %q", got, textFormMaskedCVV)
	}
}
