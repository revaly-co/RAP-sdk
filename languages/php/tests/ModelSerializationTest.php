<?php

declare(strict_types=1);

namespace Revaly\Sdk\Tests;

use PHPUnit\Framework\TestCase;
use Revaly\Sdk\Core\Model\CreditCard;
use Revaly\Sdk\Core\Model\ErrorResponse;
use Revaly\Sdk\Core\Model\GetTransactionById200Response;
use Revaly\Sdk\Core\Model\GetTransactionByMerchantTransactionId200Response;
use Revaly\Sdk\Core\Model\ListTransactions200ResponseInner;
use Revaly\Sdk\Core\Model\PaymentMethod;
use Revaly\Sdk\Core\Model\PaymentMethodRecacheRequest;
use Revaly\Sdk\Core\Model\PaymentMethodRecacheRequestPaymentMethod;
use Revaly\Sdk\Core\Model\PaymentMethodRecacheRequestPaymentMethodCreditCard;
use Revaly\Sdk\Core\Model\PaymentMethodResponse;
use Revaly\Sdk\Core\Model\PaymentMethodWriteResponse;
use Revaly\Sdk\Core\Model\PaymentRequest;
use Revaly\Sdk\Core\Model\RtnData;
use Revaly\Sdk\Core\Model\RtnDataAdditionalTransactionData;
use Revaly\Sdk\Core\Model\StoredCredentialReasonType;
use Revaly\Sdk\Core\Model\TransactionListPaymentMethod;
use Revaly\Sdk\Core\Model\TransactionListPaymentMethodItemTransaction;
use Revaly\Sdk\Core\Model\TransactionResponse;
use Revaly\Sdk\Core\ObjectSerializer;
use Revaly\Sdk\Errors\FailureClassifier;
use Revaly\Sdk\Testing\RapMockTransport;
use Revaly\Sdk\Testing\SyntheticData;
use Revaly\Sdk\Tests\Support\TestClients;

/**
 * Pins of the generated core's (de)serialization behaviour that the runtime's safety
 * posture depends on — the per-language first-investigation probes, as regression tests.
 * If a regeneration flips any of these, the runtime design assumptions must be
 * re-checked before the pin is updated.
 */
final class ModelSerializationTest extends TestCase
{
    /** A flat `listTransactions` row (the TransactionListItem branch). Synthetic values. */
    private const LIST_FLAT_ROW = '{"transactionId":"t-1","transactionDate":"2025-09-13T03:19:54.86Z",'
        . '"transactionStatus":1,"responseCode":"10000","transactionType":"Charge","amount":2500,'
        . '"currencyCode":"USD"}';

    /** A payment-method `listTransactions` row (the TransactionListPaymentMethodItem branch). */
    private const LIST_PAYMENT_METHOD_ROW = '{"transaction":{"transactionId":"t-2",'
        . '"transactionDate":"2025-12-02T14:44:42.209Z","transactionStatus":1,"message":"Succeeded!",'
        . '"responseCode":"10000","transactionType":"CreateCreditCard","paymentMethod":{'
        . '"paymentMethodId":"pm-1","lastFourDigits":"1111","firstSixDigits":"411111","cardType":"VISA",'
        . '"storageState":"Cached","issuerIdentificationNumber":"41111111"}}}';

    public function testOneOfWrapperSilentlyMergesAllBranches(): void
    {
        // PROBE PIN: the core's oneOf response wrapper is ONE flattened class carrying
        // terminal, pending AND group fields side by side — deserialization performs NO
        // discrimination (DISCRIMINATOR = null). It never throws (unlike the java
        // core's pre-fork wrapper) and never mis-binds to a wrong branch type (unlike
        // dotnet's anyOf order trap) — it simply merges. This is why the runtime's
        // reconcile helper classifies from the RAW body instead (repo rule 5).
        $pending = ObjectSerializer::deserialize(
            json_decode(SyntheticData::pending()),
            GetTransactionByMerchantTransactionId200Response::class,
        );
        self::assertInstanceOf(GetTransactionByMerchantTransactionId200Response::class, $pending);
        self::assertSame('pending', $pending->getState());
        self::assertNull($pending->getTransactionId());

        $terminal = ObjectSerializer::deserialize(
            json_decode(SyntheticData::transaction(1)),
            GetTransactionByMerchantTransactionId200Response::class,
        );
        self::assertInstanceOf(GetTransactionByMerchantTransactionId200Response::class, $terminal);
        self::assertSame(SyntheticData::DEFAULT_TRANSACTION_ID, $terminal->getTransactionId());
        self::assertNull($terminal->getState());
    }

    public function testByIdWrapperHasTheSameMergedShape(): void
    {
        // The by-id wrapper merges the terminal and GROUP branches (it has no pending
        // branch — pending intents are keyed by merchant transaction id only).
        $group = ObjectSerializer::deserialize(
            json_decode(SyntheticData::transactionGroup()),
            GetTransactionById200Response::class,
        );
        self::assertInstanceOf(GetTransactionById200Response::class, $group);
        self::assertNotNull($group->getTransactions());
        self::assertCount(1, $group->getTransactions());
        self::assertNull($group->getTransactionId());

        $terminal = ObjectSerializer::deserialize(
            json_decode(SyntheticData::transaction(1)),
            GetTransactionById200Response::class,
        );
        self::assertInstanceOf(GetTransactionById200Response::class, $terminal);
        self::assertSame(SyntheticData::DEFAULT_TRANSACTION_ID, $terminal->getTransactionId());
        self::assertNull($terminal->getTransactions());
    }

    public function testListTransactionsFlatRowBindsTheTransactionListItemFields(): void
    {
        // PROBE PIN: the listTransactions item wrapper is the same merged shape — ONE
        // class carrying the TransactionListItem fields AND the payment-method row's
        // `transaction` side by side (DISCRIMINATOR = null). "Which branch" reads as which
        // branch's fields are populated: a flat row sets the top-level fields and leaves
        // getTransaction() null.
        $row = ObjectSerializer::deserialize(
            json_decode(self::LIST_FLAT_ROW),
            ListTransactions200ResponseInner::class,
        );
        self::assertListFlatRow($row);
    }

    public function testListTransactionsPaymentMethodRowBindsTheNestedTransaction(): void
    {
        // The payment-method row populates only getTransaction(); the top-level flat
        // fields stay null. The nested card fields are read through
        // getTransaction()->getPaymentMethod().
        $row = ObjectSerializer::deserialize(
            json_decode(self::LIST_PAYMENT_METHOD_ROW),
            ListTransactions200ResponseInner::class,
        );
        self::assertListPaymentMethodRow($row);
    }

    public function testListTransactionsFlatRowWithAnUnknownAdditiveFieldStillBindsTheFlatFields(): void
    {
        // A server-newer additive top-level field is dropped (the deserializer walks only
        // the declared properties); it does not change which fields bind.
        $flat = json_decode(self::LIST_FLAT_ROW);
        $flat->futureAdditiveField = 'x';
        self::assertListFlatRow(
            ObjectSerializer::deserialize($flat, ListTransactions200ResponseInner::class),
        );
    }

    public function testListTransactionsPaymentMethodRowWithAnUnknownAdditiveFieldStillBindsTheNestedTransaction(): void
    {
        $paymentMethod = json_decode(self::LIST_PAYMENT_METHOD_ROW);
        $paymentMethod->futureAdditiveField = 'x';
        self::assertListPaymentMethodRow(
            ObjectSerializer::deserialize($paymentMethod, ListTransactions200ResponseInner::class),
        );
    }

    public function testListTransactionsArrayOfWrapperDeserializesBothShapes(): void
    {
        $rows = ObjectSerializer::deserialize(
            json_decode('[' . self::LIST_FLAT_ROW . ',' . self::LIST_PAYMENT_METHOD_ROW . ']'),
            '\Revaly\Sdk\Core\Model\ListTransactions200ResponseInner[]',
        );
        self::assertIsArray($rows);
        self::assertCount(2, $rows);
        self::assertListFlatRow($rows[0]);
        self::assertListPaymentMethodRow($rows[1]);
    }

    public function testListTransactionsCallThroughTheMockDecodesBothShapes(): void
    {
        $mock = new RapMockTransport();
        $mock->stub('GET', '/transactions')
            ->returns(200, '[' . self::LIST_FLAT_ROW . ',' . self::LIST_PAYMENT_METHOD_ROW . ']');

        $rows = TestClients::withMock($mock)->transactions()->listTransactions();

        self::assertIsArray($rows);
        self::assertCount(2, $rows);
        self::assertListFlatRow($rows[0]);
        self::assertListPaymentMethodRow($rows[1]);
    }

    public function testErrorResponseCoercesUnknownCodesButTheClassifierReadsRaw(): void
    {
        // PROBE PIN: the core model REWRITES unrecognized `code` values to
        // `unknown_default_open_api` (enumUnknownDefaultCase). The §2 contract needs
        // the verbatim open string, which is why FailureClassifier parses the raw body
        // and never the core model.
        $model = new ErrorResponse();
        $model->setCode('brand_new_code_from_oq2');
        self::assertSame('unknown_default_open_api', $model->getCode());

        [$code] = FailureClassifier::parseErrorBody(
            SyntheticData::errorBody('synthetic', 'brand_new_code_from_oq2'),
        );
        self::assertSame('brand_new_code_from_oq2', $code);
    }

    public function testOptionalEnumTypedFieldsAreOmittedWhenUnset(): void
    {
        // PROBE PIN: the dotnet core's optional-inner-enum serializer defect does NOT
        // reproduce here — unset optionals are omitted from the serialized body and no
        // enum validation runs on null values.
        $serialized = ObjectSerializer::sanitizeForSerialization(TestClients::chargeRequest());
        $json = json_encode($serialized, JSON_THROW_ON_ERROR);

        self::assertIsObject($serialized);
        self::assertObjectNotHasProperty('storedCredential', $serialized);
        self::assertObjectNotHasProperty('initiatedBy', $serialized);
        self::assertStringContainsString('"merchantTransactionId":"mtx-synthetic-1"', $json);
        self::assertStringContainsString('"amount":1999', $json);
    }

    public function testStandaloneEnumDeserializeThrowsOnUnknownWireValues(): void
    {
        // PROBE PIN (generator-bakeoff §A3): standalone-enum-typed properties THROW on
        // server-newer-than-spec wire values instead of coercing. The runtime contains
        // this on response paths by classifying an unreadable 2xx as OutcomeUnknown
        // (see ClassificationTest::testUnreadable200ClassifiesOutcomeUnknown).
        $this->expectException(\InvalidArgumentException::class);
        ObjectSerializer::deserialize('brand_new_reason', StoredCredentialReasonType::class);
    }

    public function testKnownEnumValuesDeserializeVerbatim(): void
    {
        self::assertSame(
            'recurring',
            ObjectSerializer::deserialize('recurring', StoredCredentialReasonType::class),
        );
    }

    // ADR-SDK-020 amendment of 2026-12-10 (SC-1078), decision 7: a model's text forms (the
    // string cast, var_dump and print_r) print [scrubbed] for each card field that holds a
    // value, at every depth; an absent or null field prints as before; the JSON forms keep
    // every value. Synthetic values only.

    private const REPLACEMENT_CARD_NUMBER = '1078107910781079';
    private const MASKED_CARD_NUMBER = '****-****-****-4242';
    private const MASKED_CVV = '***';
    private const CARD_NUMBER = '4242424242424242';
    private const CVV = '737';
    private const RECACHE_CVV = '7373';
    private const FULL_PAN = '5555555555554444';

    private static function cardResponse(): PaymentMethodResponse
    {
        $method = new PaymentMethodResponse();
        $method->setPaymentMethodId('pm-synthetic-1');
        $method->setCreditCardNumber(self::MASKED_CARD_NUMBER);
        $method->setCvv(self::MASKED_CVV);
        $method->setReplacementCardNumber(self::REPLACEMENT_CARD_NUMBER);
        $method->setLastFourDigits('4242');
        $method->setCardReplaced(true);

        return $method;
    }

    private static function transactionWith(PaymentMethodResponse $method): TransactionResponse
    {
        $transaction = new TransactionResponse();
        $transaction->setTransactionId(SyntheticData::DEFAULT_TRANSACTION_ID);
        $transaction->setPaymentMethod($method);

        return $transaction;
    }

    private static function cardChargeRequest(): PaymentRequest
    {
        $card = new CreditCard();
        $card->setNumber(self::CARD_NUMBER);
        $card->setCardVerificationCode(self::CVV);
        $card->setExpiryMonth('12');
        $card->setExpiryYear('2030');
        $method = new PaymentMethod();
        $method->setCreditCard($card);
        $transactionData = new RtnDataAdditionalTransactionData();
        $transactionData->setFullPan(self::FULL_PAN);
        $rtnData = new RtnData();
        $rtnData->setAdditionalTransactionData($transactionData);
        $request = TestClients::chargeRequest();
        $request->setPaymentMethod($method);
        $request->setRtnData($rtnData);

        return $request;
    }

    private static function recacheRequest(): PaymentMethodRecacheRequest
    {
        $card = new PaymentMethodRecacheRequestPaymentMethodCreditCard();
        $card->setVerificationValue(self::RECACHE_CVV);
        $method = new PaymentMethodRecacheRequestPaymentMethod();
        $method->setCreditCard($card);
        $request = new PaymentMethodRecacheRequest();
        $request->setPaymentMethod($method);

        return $request;
    }

    /** @return array{string: string, var_dump: string, print_r: string} */
    private static function textForms(object $model): array
    {
        ob_start();
        var_dump($model);
        // Drop the object handles (#123), which are run-dependent numbers a value check
        // could match by chance.
        $dump = (string) preg_replace('/\)#\d+ \(/', ') (', (string) ob_get_clean());

        return ['string' => (string) $model, 'var_dump' => $dump, 'print_r' => print_r($model, true)];
    }

    /**
     * @param list<string> $values
     */
    private static function assertTextFormsScrubbed(object $model, array $values, int $scrubbedCount): void
    {
        foreach (self::textForms($model) as $form => $text) {
            foreach ($values as $value) {
                self::assertStringNotContainsString($value, $text, "$form printed a card field value");
            }
            self::assertSame(
                $scrubbedCount,
                substr_count($text, '[scrubbed]'),
                "$form printed [scrubbed] an unexpected number of times:\n$text",
            );
        }
    }

    public function testPaymentMethodResponseTextFormsScrubTheCardFields(): void
    {
        $method = self::cardResponse();

        self::assertTextFormsScrubbed(
            $method,
            [self::REPLACEMENT_CARD_NUMBER, self::MASKED_CARD_NUMBER, self::MASKED_CVV],
            3,
        );
        // The fields beside them still print.
        self::assertStringContainsString('pm-synthetic-1', (string) $method);
        self::assertStringContainsString('"lastFourDigits": "4242"', (string) $method);
        self::assertStringContainsString('"replacementCardNumber": "[scrubbed]"', (string) $method);
        self::assertStringContainsString('["replacement_card_number"]=>' . "\n  string(10) \"[scrubbed]\"", self::textForms($method)['var_dump']);
    }

    public function testNestedPaymentMethodResponseTextFormsScrubTheCardFields(): void
    {
        $transaction = self::transactionWith(self::cardResponse());

        self::assertTextFormsScrubbed(
            $transaction,
            [self::REPLACEMENT_CARD_NUMBER, self::MASKED_CARD_NUMBER, self::MASKED_CVV],
            3,
        );
        self::assertStringContainsString(SyntheticData::DEFAULT_TRANSACTION_ID, (string) $transaction);
    }

    public function testChargeRequestTextFormsScrubTheCardNumberCvvAndFullPan(): void
    {
        $request = self::cardChargeRequest();

        self::assertTextFormsScrubbed($request, [self::CARD_NUMBER, self::CVV, self::FULL_PAN], 3);
        self::assertStringContainsString('"expiryYear": "2030"', (string) $request);
        self::assertStringContainsString(SyntheticData::DEFAULT_MERCHANT_TRANSACTION_ID, (string) $request);

        // The card on its own too.
        $card = $request->getPaymentMethod()->getCreditCard();
        self::assertTextFormsScrubbed($card, [self::CARD_NUMBER, self::CVV], 2);
    }

    public function testRecacheRequestTextFormsScrubTheVerificationValue(): void
    {
        $request = self::recacheRequest();

        self::assertTextFormsScrubbed($request, [self::RECACHE_CVV], 1);
        self::assertTextFormsScrubbed($request->getPaymentMethod()->getCreditCard(), [self::RECACHE_CVV], 1);
    }

    public function testAbsentOrNullCardFieldsPrintAsBefore(): void
    {
        // replacementCardNumber absent, creditCardNumber and cvv explicitly null (nullable).
        $method = new PaymentMethodResponse();
        $method->setPaymentMethodId('pm-synthetic-1');
        $method->setCreditCardNumber(null);
        $method->setCvv(null);

        foreach (self::textForms($method) as $form => $text) {
            self::assertStringNotContainsString('[scrubbed]', $text, "$form scrubbed an absent or null field");
        }
        $string = (string) $method;
        self::assertStringContainsString('"creditCardNumber": null', $string);
        self::assertStringContainsString('"cvv": null', $string);
        self::assertStringNotContainsString('replacementCardNumber', $string);
        $dump = self::textForms($method)['var_dump'];
        self::assertStringContainsString('["replacement_card_number"]=>' . "\n  NULL", $dump);
        self::assertStringContainsString('["credit_card_number"]=>' . "\n  NULL", $dump);
    }

    private const WRITE_MASKED_CARD_NUMBER = '****-****-****-1881';
    private const LIST_MASKED_CARD_NUMBER = '****-****-****-5100';

    public function testPaymentMethodWriteResponseTextFormsScrubTheCardFields(): void
    {
        $method = new PaymentMethodWriteResponse();
        $method->setPaymentMethodId('pm-synthetic-write');
        $method->setCreditCardNumber(self::WRITE_MASKED_CARD_NUMBER);
        $method->setCvv(self::MASKED_CVV);

        self::assertTextFormsScrubbed($method, [self::WRITE_MASKED_CARD_NUMBER, self::MASKED_CVV], 2);
        self::assertStringContainsString('pm-synthetic-write', (string) $method);
        self::assertStringContainsString('"creditCardNumber": "[scrubbed]"', (string) $method);
        self::assertStringContainsString('"cvv": "[scrubbed]"', (string) $method);
    }

    public function testPaymentMethodWriteResponseAbsentOrNullCardFieldsPrintAsBefore(): void
    {
        // creditCardNumber explicitly null (nullable), cvv absent.
        $method = new PaymentMethodWriteResponse();
        $method->setPaymentMethodId('pm-synthetic-write');
        $method->setCreditCardNumber(null);

        foreach (self::textForms($method) as $form => $text) {
            self::assertStringNotContainsString('[scrubbed]', $text, "$form scrubbed an absent or null field");
        }
        $string = (string) $method;
        self::assertStringContainsString('"creditCardNumber": null', $string);
        self::assertStringNotContainsString('"cvv"', $string);
        $dump = self::textForms($method)['var_dump'];
        self::assertStringContainsString('["credit_card_number"]=>' . "\n  NULL", $dump);
        self::assertStringContainsString('["cvv"]=>' . "\n  NULL", $dump);
    }

    private static function listPaymentMethod(): TransactionListPaymentMethod
    {
        $method = new TransactionListPaymentMethod();
        $method->setPaymentMethodId('pm-synthetic-list');
        $method->setCreditCardNumber(self::LIST_MASKED_CARD_NUMBER);
        $method->setLastFourDigits('5100');

        return $method;
    }

    public function testTransactionListPaymentMethodTextFormsScrubTheCardNumber(): void
    {
        $method = self::listPaymentMethod();

        self::assertTextFormsScrubbed($method, [self::LIST_MASKED_CARD_NUMBER], 1);
        self::assertStringContainsString('"creditCardNumber": "[scrubbed]"', (string) $method);
        self::assertStringContainsString('"lastFourDigits": "5100"', (string) $method);
    }

    public function testNestedTransactionListPaymentMethodTextFormsScrubTheCardNumber(): void
    {
        // The list row's parents: ListTransactions200ResponseInner -> transaction
        // (TransactionListPaymentMethodItemTransaction) -> paymentMethod.
        $transaction = new TransactionListPaymentMethodItemTransaction();
        $transaction->setTransactionId('t-synthetic-list');
        $transaction->setPaymentMethod(self::listPaymentMethod());
        $row = new ListTransactions200ResponseInner();
        $row->setTransaction($transaction);

        self::assertTextFormsScrubbed($transaction, [self::LIST_MASKED_CARD_NUMBER], 1);
        self::assertTextFormsScrubbed($row, [self::LIST_MASKED_CARD_NUMBER], 1);
        self::assertStringContainsString('t-synthetic-list', (string) $row);
        self::assertStringContainsString('pm-synthetic-list', (string) $row);

        // The JSON form keeps the value and reads back.
        $json = json_encode($row, JSON_THROW_ON_ERROR);
        self::assertStringContainsString('"creditCardNumber":"' . self::LIST_MASKED_CARD_NUMBER . '"', $json);
        $read = ObjectSerializer::deserialize(json_decode($json), ListTransactions200ResponseInner::class);
        self::assertSame(
            self::LIST_MASKED_CARD_NUMBER,
            $read->getTransaction()->getPaymentMethod()->getCreditCardNumber(),
        );
    }

    public function testTransactionListPaymentMethodAbsentCardNumberPrintsAsBefore(): void
    {
        // creditCardNumber is not nullable here (the setter refuses null), so only absent.
        $method = new TransactionListPaymentMethod();
        $method->setPaymentMethodId('pm-synthetic-list');

        foreach (self::textForms($method) as $form => $text) {
            self::assertStringNotContainsString('[scrubbed]', $text, "$form scrubbed an absent field");
        }
        self::assertStringNotContainsString('creditCardNumber', (string) $method);
        self::assertStringContainsString(
            '["credit_card_number"]=>' . "\n  NULL",
            self::textForms($method)['var_dump'],
        );
    }

    public function testJsonFormsKeepEveryCardValueAndRoundTrip(): void
    {
        $transaction = self::transactionWith(self::cardResponse());

        foreach ([json_encode($transaction, JSON_THROW_ON_ERROR), $transaction->toHeaderValue()] as $json) {
            self::assertStringContainsString('"replacementCardNumber":"' . self::REPLACEMENT_CARD_NUMBER . '"', $json);
            self::assertStringContainsString('"creditCardNumber":"' . self::MASKED_CARD_NUMBER . '"', $json);
            self::assertStringContainsString('"cvv":"' . self::MASKED_CVV . '"', $json);
            self::assertStringNotContainsString('[scrubbed]', $json);
        }

        $read = ObjectSerializer::deserialize(
            json_decode(json_encode($transaction, JSON_THROW_ON_ERROR)),
            TransactionResponse::class,
        );
        self::assertInstanceOf(TransactionResponse::class, $read);
        self::assertSame(self::REPLACEMENT_CARD_NUMBER, $read->getPaymentMethod()->getReplacementCardNumber());
        self::assertSame(self::MASKED_CARD_NUMBER, $read->getPaymentMethod()->getCreditCardNumber());
        self::assertSame(self::MASKED_CVV, $read->getPaymentMethod()->getCvv());

        $request = self::cardChargeRequest();
        $json = json_encode($request, JSON_THROW_ON_ERROR);
        self::assertStringContainsString('"number":"' . self::CARD_NUMBER . '"', $json);
        self::assertStringContainsString('"cardVerificationCode":"' . self::CVV . '"', $json);
        self::assertStringContainsString('"fullPan":"' . self::FULL_PAN . '"', $json);
        $readRequest = ObjectSerializer::deserialize(json_decode($json), PaymentRequest::class);
        self::assertSame(self::CARD_NUMBER, $readRequest->getPaymentMethod()->getCreditCard()->getNumber());
        self::assertSame(self::CVV, $readRequest->getPaymentMethod()->getCreditCard()->getCardVerificationCode());
        self::assertSame(self::FULL_PAN, $readRequest->getRtnData()->getAdditionalTransactionData()->getFullPan());

        $recache = json_encode(self::recacheRequest(), JSON_THROW_ON_ERROR);
        self::assertStringContainsString('"verificationValue":"' . self::RECACHE_CVV . '"', $recache);
    }

    private static function assertListFlatRow(mixed $row): void
    {
        self::assertInstanceOf(ListTransactions200ResponseInner::class, $row);
        self::assertSame('t-1', $row->getTransactionId());
        self::assertInstanceOf(\DateTime::class, $row->getTransactionDate());
        self::assertSame(1, $row->getTransactionStatus());
        self::assertSame('10000', $row->getResponseCode());
        self::assertSame('Charge', $row->getTransactionType());
        self::assertSame(2500, $row->getAmount());
        self::assertSame('USD', $row->getCurrencyCode());
        self::assertNull($row->getTransaction());
    }

    private static function assertListPaymentMethodRow(mixed $row): void
    {
        self::assertInstanceOf(ListTransactions200ResponseInner::class, $row);
        self::assertNull($row->getTransactionId());
        self::assertNull($row->getResponseCode());

        $transaction = $row->getTransaction();
        self::assertInstanceOf(TransactionListPaymentMethodItemTransaction::class, $transaction);
        self::assertSame('t-2', $transaction->getTransactionId());
        self::assertInstanceOf(\DateTime::class, $transaction->getTransactionDate());
        self::assertSame(1, $transaction->getTransactionStatus());
        self::assertSame('Succeeded!', $transaction->getMessage());
        self::assertSame('CreateCreditCard', $transaction->getTransactionType());

        $paymentMethod = $transaction->getPaymentMethod();
        self::assertInstanceOf(TransactionListPaymentMethod::class, $paymentMethod);
        self::assertSame('pm-1', $paymentMethod->getPaymentMethodId());
        self::assertSame('1111', $paymentMethod->getLastFourDigits());
        self::assertSame('411111', $paymentMethod->getFirstSixDigits());
        self::assertSame('VISA', $paymentMethod->getCardType());
    }
}
