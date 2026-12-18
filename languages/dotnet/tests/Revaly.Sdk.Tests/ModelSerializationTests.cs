using System.Net;
using System.Text.Json;
using Microsoft.Extensions.DependencyInjection;
using Revaly.Sdk.Core.Client;
using Revaly.Sdk.Core.Model;
using Revaly.Sdk.Logging;
using Revaly.Sdk.Testing;
using Revaly.Sdk.Tests.TestSupport;

namespace Revaly.Sdk.Tests;

/// <summary>
/// Regression coverage for the forked generichost JsonConverter template
/// (pipeline/dotnet/templates/libraries/generichost/JsonConverter.mustache): optional
/// inner enums must be guarded by Option.IsSet — the stock template dereferenced the
/// unset Option and crashed any request that omitted them. Also pins the listTransactions
/// oneOf wrapper (ListTransactions200ResponseInner): each row binds its own branch, and an
/// unknown additive field never moves it. Also pins the ADR-SDK-020 amendment of
/// 2026-12-10 (SC-1078): a model's ToString() prints [scrubbed] for each card field that
/// holds a value, on its own and nested, while properties and JSON keep every value.
/// </summary>
public class ModelSerializationTests
{
    private const string FlatRow =
        "{\"transactionId\":\"t-1\",\"transactionDate\":\"2025-09-13T03:19:54.86Z\",\"transactionStatus\":1," +
        "\"responseCode\":\"10000\",\"transactionType\":\"Charge\",\"amount\":2500,\"currencyCode\":\"USD\"}";

    private const string PaymentMethodRow =
        "{\"transaction\":{\"transactionId\":\"t-2\",\"transactionDate\":\"2025-12-02T14:44:42.209Z\"," +
        "\"transactionStatus\":1,\"message\":\"Succeeded!\",\"responseCode\":\"10000\"," +
        "\"transactionType\":\"CreateCreditCard\",\"paymentMethod\":{\"paymentMethodId\":\"pm-1\"," +
        "\"lastFourDigits\":\"1111\",\"firstSixDigits\":\"411111\",\"cardType\":\"VISA\"," +
        "\"storageState\":\"Cached\",\"issuerIdentificationNumber\":\"41111111\"}}}";

    private static string WithAdditiveField(string row) => row[..^1] + ",\"futureAdditiveField\":\"x\"}";

    private static async Task<List<ListTransactions200ResponseInner>> ListTransactionsAsync(params string[] rows)
    {
        var mock = new RapMockTransport();
        mock.Stub(HttpMethod.Get, "/transactions")
            .Returns(System.Net.HttpStatusCode.OK, "[" + string.Join(",", rows) + "]");
        using var client = TestClient.Create(mock);

        var response = await client.Transactions.ListTransactionsAsync();

        // Ok(), not TryOk(): a converter failure must surface here, not log and return false.
        var items = response.Ok();
        Assert.NotNull(items);
        return items;
    }

    [Fact]
    public async Task List_transactions_binds_a_flat_row_to_TransactionListItem()
    {
        var item = Assert.Single(await ListTransactionsAsync(FlatRow));

        Assert.Null(item.TransactionListPaymentMethodItem);
        var row = Assert.IsType<TransactionListItem>(item.TransactionListItem);
        Assert.Equal("t-1", row.TransactionId);
        Assert.Equal(new DateTime(2025, 9, 13, 3, 19, 54, 860, DateTimeKind.Utc), row.TransactionDate);
        Assert.Equal(1, row.TransactionStatus);
        Assert.Equal("10000", row.ResponseCode);
        Assert.Equal("Charge", row.TransactionType);
        Assert.Equal(2500L, row.Amount);
        Assert.Equal("USD", row.CurrencyCode);
    }

    [Fact]
    public async Task List_transactions_binds_a_payment_method_row_to_TransactionListPaymentMethodItem()
    {
        var item = Assert.Single(await ListTransactionsAsync(PaymentMethodRow));

        Assert.Null(item.TransactionListItem);
        var transaction = Assert.IsType<TransactionListPaymentMethodItem>(item.TransactionListPaymentMethodItem).Transaction;
        Assert.Equal("t-2", transaction.TransactionId);
        Assert.Equal(new DateTime(2025, 12, 2, 14, 44, 42, 209, DateTimeKind.Utc), transaction.TransactionDate);
        Assert.Equal(1, transaction.TransactionStatus);
        Assert.Equal("Succeeded!", transaction.Message);
        Assert.Equal("10000", transaction.ResponseCode);
        Assert.Equal("CreateCreditCard", transaction.TransactionType);
        var paymentMethod = Assert.IsType<TransactionListPaymentMethod>(transaction.PaymentMethod);
        Assert.Equal("pm-1", paymentMethod.PaymentMethodId);
        Assert.Equal("1111", paymentMethod.LastFourDigits);
        Assert.Equal("411111", paymentMethod.FirstSixDigits);
        Assert.Equal("VISA", paymentMethod.CardType);
        Assert.Equal("Cached", paymentMethod.StorageState);
    }

    [Fact]
    public async Task List_transactions_keeps_a_flat_row_with_an_unknown_additive_field_on_TransactionListItem()
    {
        var item = Assert.Single(await ListTransactionsAsync(WithAdditiveField(FlatRow)));

        Assert.Null(item.TransactionListPaymentMethodItem);
        Assert.Equal("t-1", Assert.IsType<TransactionListItem>(item.TransactionListItem).TransactionId);
    }

    [Fact]
    public async Task List_transactions_keeps_a_payment_method_row_with_an_unknown_additive_field_on_TransactionListPaymentMethodItem()
    {
        var item = Assert.Single(await ListTransactionsAsync(WithAdditiveField(PaymentMethodRow)));

        Assert.Null(item.TransactionListItem);
        var transaction = Assert.IsType<TransactionListPaymentMethodItem>(item.TransactionListPaymentMethodItem).Transaction;
        Assert.Equal("t-2", transaction.TransactionId);
        Assert.Equal("1111", Assert.IsType<TransactionListPaymentMethod>(transaction.PaymentMethod).LastFourDigits);
    }

    [Fact]
    public async Task List_transactions_decodes_a_mixed_page_to_each_rows_own_branch()
    {
        var items = await ListTransactionsAsync(FlatRow, PaymentMethodRow);

        Assert.Collection(items,
            flat => Assert.Equal("t-1", Assert.IsType<TransactionListItem>(flat.TransactionListItem).TransactionId),
            pm => Assert.Equal("t-2", Assert.IsType<TransactionListPaymentMethodItem>(pm.TransactionListPaymentMethodItem).Transaction.TransactionId));
    }

    [Fact]
    public async Task Optional_enums_may_be_omitted_and_stay_off_the_wire()
    {
        var mock = new RapMockTransport();
        mock.Charge().ReturnsApproved();
        using var client = TestClient.Create(mock);

        // ChargeRequest omits paymentMethodType and cardType entirely.
        var response = await client.Payments.ChargePaymentAsync(TestClient.ChargeRequest());

        Assert.True(response.TryOk(out _));
        var body = Assert.Single(mock.Requests).Body!;
        Assert.DoesNotContain("paymentMethodType", body, StringComparison.Ordinal);
        Assert.DoesNotContain("cardType", body, StringComparison.Ordinal);
    }

    [Fact]
    public async Task Optional_enums_serialize_their_wire_values_when_set()
    {
        var mock = new RapMockTransport();
        mock.Charge().ReturnsApproved();
        using var client = TestClient.Create(mock);

        var request = new PaymentRequest(
            amount: 1999,
            merchantTransactionId: SyntheticData.MerchantTransactionId,
            paymentMethodType: new Option<PaymentRequest.PaymentMethodTypeEnum?>(
                PaymentRequest.PaymentMethodTypeEnum.CreditCard),
            currency: new Option<string?>("USD"),
            paymentMethod: new Option<PaymentMethod?>(new PaymentMethod(
                creditCard: new Option<CreditCard?>(new CreditCard(
                    SyntheticData.TestPan, "12", "2030",
                    cardVerificationCode: new Option<string?>(SyntheticData.TestCvv),
                    cardType: new Option<CreditCard.CardTypeEnum?>(CreditCard.CardTypeEnum.Visa))))));

        await client.Payments.ChargePaymentAsync(request);

        var body = Assert.Single(mock.Requests).Body!;
        Assert.Contains("\"paymentMethodType\":\"creditCard\"", body, StringComparison.Ordinal);
        Assert.Contains("\"cardType\":\"visa\"", body, StringComparison.Ordinal);
    }

    // ADR-SDK-020 amendment of 2026-12-10 (SC-1078), decision 7. Synthetic values only.
    private const string ReplacementCardNumber = "1078107910781079";
    private const string MaskedCardNumber = "****-****-****-4242";
    private const string MaskedCvv = "***";
    private const string CardNumber = "4242424242424242";
    private const string CardCvv = "737";
    private const string RecacheVerificationValue = "7373";
    private const string RtnFullPan = "4000056655665556";

    private const string ChargeResponseWithReplacementCard =
        "{\"transactionId\":\"" + SyntheticData.TransactionId + "\",\"transactionStatus\":1," +
        "\"transactionType\":\"charge\",\"merchantTransactionId\":\"" + SyntheticData.MerchantTransactionId + "\"," +
        "\"currency\":\"USD\",\"amount\":1999,\"paymentMethod\":{\"paymentMethodId\":\"pm-1\"," +
        "\"creditCardNumber\":\"" + MaskedCardNumber + "\",\"expiryMonth\":\"11\",\"expiryYear\":\"2031\"," +
        "\"cardReplaced\":true,\"replacementCardNumber\":\"" + ReplacementCardNumber + "\"," +
        "\"cvv\":\"" + MaskedCvv + "\",\"lastFourDigits\":\"1079\"}}";

    private static async Task<TransactionResponse> ChargeReturningAsync(string responseBody)
    {
        var mock = new RapMockTransport();
        mock.Charge().Returns(HttpStatusCode.OK, responseBody);
        using var client = TestClient.Create(mock);

        var transaction = (await client.Payments.ChargePaymentAsync(TestClient.ChargeRequest())).Ok();

        Assert.NotNull(transaction);
        return transaction;
    }

    private static JsonSerializerOptions CoreJsonOptions()
    {
        var services = new ServiceCollection();
        _ = new HostConfiguration(services);
        using var provider = services.BuildServiceProvider();
        return provider.GetRequiredService<JsonSerializerOptionsProvider>().Options;
    }

    private static void AssertScrubbed(string text, string member, string value)
    {
        Assert.DoesNotContain(value, text, StringComparison.Ordinal);
        Assert.Contains($"  {member}: {RapScrubber.Scrubbed}\n", text, StringComparison.Ordinal);
    }

    private static PaymentRequest ChargeRequestWithCard(CreditCard card)
        => new(
            amount: 1999,
            merchantTransactionId: SyntheticData.MerchantTransactionId,
            currency: new Option<string?>("USD"),
            paymentMethod: new Option<PaymentMethod?>(new PaymentMethod(
                creditCard: new Option<CreditCard?>(card))));

    [Fact]
    public async Task Text_form_of_a_charge_response_prints_scrubbed_for_the_returned_card_fields()
    {
        var transaction = await ChargeReturningAsync(ChargeResponseWithReplacementCard);
        var paymentMethod = Assert.IsType<PaymentMethodResponse>(transaction.PaymentMethod);

        // The values themselves are unchanged: the merchant reads and stores them in code.
        Assert.Equal(ReplacementCardNumber, paymentMethod.ReplacementCardNumber);
        Assert.Equal(MaskedCardNumber, paymentMethod.CreditCardNumber);
        Assert.Equal(MaskedCvv, paymentMethod.Cvv);

        // On its own, and nested: TransactionResponse.ToString() calls the nested model's.
        foreach (var text in new[] { paymentMethod.ToString(), transaction.ToString() })
        {
            AssertScrubbed(text, "ReplacementCardNumber", ReplacementCardNumber);
            AssertScrubbed(text, "CreditCardNumber", MaskedCardNumber);
            AssertScrubbed(text, "Cvv", MaskedCvv);
            // Every other field prints as before.
            Assert.Contains("  LastFourDigits: 1079\n", text, StringComparison.Ordinal);
            Assert.Contains("  ExpiryMonth: 11\n", text, StringComparison.Ordinal);
        }
    }

    [Fact]
    public void Text_form_of_a_charge_request_prints_scrubbed_for_the_card_number_and_verification_code()
    {
        var card = new CreditCard(CardNumber, "12", "2030", cardVerificationCode: new Option<string?>(CardCvv));
        var request = ChargeRequestWithCard(card);

        Assert.Equal(CardNumber, card.Number);
        Assert.Equal(CardCvv, card.CardVerificationCode);

        // On its own, and nested: PaymentRequest -> PaymentMethod -> CreditCard.
        foreach (var text in new[] { card.ToString(), request.ToString() })
        {
            AssertScrubbed(text, "Number", CardNumber);
            AssertScrubbed(text, "CardVerificationCode", CardCvv);
            Assert.Contains("  ExpiryMonth: 12\n", text, StringComparison.Ordinal);
            Assert.Contains("  ExpiryYear: 2030\n", text, StringComparison.Ordinal);
        }
    }

    [Fact]
    public void Text_form_of_a_recache_request_prints_scrubbed_for_the_verification_value()
    {
        var card = new PaymentMethodRecacheRequestPaymentMethodCreditCard(RecacheVerificationValue);
        var request = new PaymentMethodRecacheRequest(new PaymentMethodRecacheRequestPaymentMethod(card));

        Assert.Equal(RecacheVerificationValue, card.VerificationValue);
        foreach (var text in new[] { card.ToString(), request.ToString() })
        {
            AssertScrubbed(text, "VerificationValue", RecacheVerificationValue);
        }
    }

    [Fact]
    public void Text_form_of_rtn_data_prints_scrubbed_for_the_full_pan()
    {
        var additional = new RtnDataAdditionalTransactionData(fullPan: new Option<string?>(RtnFullPan));
        var rtnData = new RtnData(additionalTransactionData: new Option<RtnDataAdditionalTransactionData?>(additional));

        Assert.Equal(RtnFullPan, additional.FullPan);
        foreach (var text in new[] { additional.ToString(), rtnData.ToString() })
        {
            AssertScrubbed(text, "FullPan", RtnFullPan);
        }
    }

    [Fact]
    public void Text_form_prints_an_absent_or_null_card_field_as_before()
    {
        var nullOption = new Option<string?>(null);
        var responses = new[]
        {
            new PaymentMethodResponse(),
            new PaymentMethodResponse(creditCardNumber: nullOption, replacementCardNumber: nullOption, cvv: nullOption),
        };
        foreach (var text in responses.Select(r => r.ToString()))
        {
            Assert.Contains("  CreditCardNumber: \n", text, StringComparison.Ordinal);
            Assert.Contains("  ReplacementCardNumber: \n", text, StringComparison.Ordinal);
            Assert.Contains("  Cvv: \n", text, StringComparison.Ordinal);
            Assert.DoesNotContain(RapScrubber.Scrubbed, text, StringComparison.Ordinal);
        }

        foreach (var text in new[]
                 {
                     new RtnDataAdditionalTransactionData().ToString(),
                     new RtnDataAdditionalTransactionData(fullPan: nullOption).ToString(),
                 })
        {
            Assert.Contains("  FullPan: \n", text, StringComparison.Ordinal);
            Assert.DoesNotContain(RapScrubber.Scrubbed, text, StringComparison.Ordinal);
        }

        foreach (var text in new[]
                 {
                     new CreditCard(CardNumber, "12", "2030").ToString(),
                     new CreditCard(CardNumber, "12", "2030", cardVerificationCode: nullOption).ToString(),
                 })
        {
            Assert.Contains("  CardVerificationCode: \n", text, StringComparison.Ordinal);
        }
    }

    [Fact]
    public void Text_form_of_a_payment_method_write_response_prints_scrubbed_for_the_masked_card_fields()
    {
        // PaymentMethodWriteResponse is a top-level response (create/update payment method):
        // no model nests it, so its own ToString() is the text form.
        var response = new PaymentMethodWriteResponse(
            paymentMethodId: new Option<string?>("pm-1"),
            creditCardNumber: new Option<string?>(MaskedCardNumber),
            cvv: new Option<string?>(MaskedCvv),
            lastFourDigits: new Option<string?>("4242"));

        Assert.Equal(MaskedCardNumber, response.CreditCardNumber);
        Assert.Equal(MaskedCvv, response.Cvv);
        var text = response.ToString();
        AssertScrubbed(text, "CreditCardNumber", MaskedCardNumber);
        AssertScrubbed(text, "Cvv", MaskedCvv);
        Assert.Contains("  PaymentMethodId: pm-1\n", text, StringComparison.Ordinal);
        Assert.Contains("  LastFourDigits: 4242\n", text, StringComparison.Ordinal);

        var nullOption = new Option<string?>(null);
        foreach (var unset in new[]
                 {
                     new PaymentMethodWriteResponse().ToString(),
                     new PaymentMethodWriteResponse(creditCardNumber: nullOption, cvv: nullOption).ToString(),
                 })
        {
            Assert.Contains("  CreditCardNumber: \n", unset, StringComparison.Ordinal);
            Assert.Contains("  Cvv: \n", unset, StringComparison.Ordinal);
            Assert.DoesNotContain(RapScrubber.Scrubbed, unset, StringComparison.Ordinal);
        }
    }

    [Fact]
    public async Task Text_form_of_a_transaction_list_payment_method_prints_scrubbed_for_the_masked_card_number()
    {
        var row = PaymentMethodRow.Replace(
            "\"paymentMethodId\":\"pm-1\",",
            "\"paymentMethodId\":\"pm-1\",\"creditCardNumber\":\"" + MaskedCardNumber + "\",",
            StringComparison.Ordinal);
        var item = Assert.IsType<TransactionListPaymentMethodItem>(
            Assert.Single(await ListTransactionsAsync(row)).TransactionListPaymentMethodItem);
        var paymentMethod = Assert.IsType<TransactionListPaymentMethod>(item.Transaction.PaymentMethod);

        Assert.Equal(MaskedCardNumber, paymentMethod.CreditCardNumber);
        // On its own, and nested: TransactionListPaymentMethodItem -> transaction -> paymentMethod.
        foreach (var text in new[] { paymentMethod.ToString(), item.Transaction.ToString(), item.ToString() })
        {
            AssertScrubbed(text, "CreditCardNumber", MaskedCardNumber);
            Assert.Contains("  LastFourDigits: 1111\n", text, StringComparison.Ordinal);
        }

        var nullOption = new Option<string?>(null);
        foreach (var unset in new[]
                 {
                     new TransactionListPaymentMethod().ToString(),
                     new TransactionListPaymentMethod(creditCardNumber: nullOption).ToString(),
                     Assert.Single(await ListTransactionsAsync(PaymentMethodRow)).TransactionListPaymentMethodItem!.ToString(),
                 })
        {
            Assert.Contains("  CreditCardNumber: \n", unset, StringComparison.Ordinal);
            Assert.DoesNotContain(RapScrubber.Scrubbed, unset, StringComparison.Ordinal);
        }
    }

    [Fact]
    public async Task Json_form_keeps_every_card_field_value_and_round_trips_it()
    {
        var options = CoreJsonOptions();

        var transaction = await ChargeReturningAsync(ChargeResponseWithReplacementCard);
        var responseJson = JsonSerializer.Serialize(transaction, options);
        Assert.Contains($"\"replacementCardNumber\":\"{ReplacementCardNumber}\"", responseJson, StringComparison.Ordinal);
        Assert.Contains($"\"creditCardNumber\":\"{MaskedCardNumber}\"", responseJson, StringComparison.Ordinal);
        Assert.Contains($"\"cvv\":\"{MaskedCvv}\"", responseJson, StringComparison.Ordinal);
        var paymentMethodBack = JsonSerializer.Deserialize<TransactionResponse>(responseJson, options)!.PaymentMethod!;
        Assert.Equal(ReplacementCardNumber, paymentMethodBack.ReplacementCardNumber);
        Assert.Equal(MaskedCardNumber, paymentMethodBack.CreditCardNumber);
        Assert.Equal(MaskedCvv, paymentMethodBack.Cvv);

        var card = new CreditCard(CardNumber, "12", "2030", cardVerificationCode: new Option<string?>(CardCvv));
        var cardJson = JsonSerializer.Serialize(card, options);
        Assert.Contains($"\"number\":\"{CardNumber}\"", cardJson, StringComparison.Ordinal);
        Assert.Contains($"\"cardVerificationCode\":\"{CardCvv}\"", cardJson, StringComparison.Ordinal);
        var cardBack = JsonSerializer.Deserialize<CreditCard>(cardJson, options)!;
        Assert.Equal(CardNumber, cardBack.Number);
        Assert.Equal(CardCvv, cardBack.CardVerificationCode);

        var recache = new PaymentMethodRecacheRequestPaymentMethodCreditCard(RecacheVerificationValue);
        var recacheJson = JsonSerializer.Serialize(recache, options);
        Assert.Contains($"\"verificationValue\":\"{RecacheVerificationValue}\"", recacheJson, StringComparison.Ordinal);
        Assert.Equal(RecacheVerificationValue,
            JsonSerializer.Deserialize<PaymentMethodRecacheRequestPaymentMethodCreditCard>(recacheJson, options)!.VerificationValue);

        var additional = new RtnDataAdditionalTransactionData(fullPan: new Option<string?>(RtnFullPan));
        var additionalJson = JsonSerializer.Serialize(additional, options);
        Assert.Contains($"\"fullPan\":\"{RtnFullPan}\"", additionalJson, StringComparison.Ordinal);
        Assert.Equal(RtnFullPan,
            JsonSerializer.Deserialize<RtnDataAdditionalTransactionData>(additionalJson, options)!.FullPan);

        // The request the SDK sends still carries the card values on the wire.
        var mock = new RapMockTransport();
        mock.Charge().ReturnsApproved();
        using var client = TestClient.Create(mock);
        await client.Payments.ChargePaymentAsync(ChargeRequestWithCard(card));
        var body = Assert.Single(mock.Requests).Body!;
        Assert.Contains($"\"number\":\"{CardNumber}\"", body, StringComparison.Ordinal);
        Assert.Contains($"\"cardVerificationCode\":\"{CardCvv}\"", body, StringComparison.Ordinal);
    }
}
