/** The event rules of docs/api/ar-events.schema.json. */
@IsTest
private class ArEventValidatorTest {
    @IsTest
    static void acceptsEveryEventType() {
        List<String> eventTypes = new List<String>{
            'INVOICE_ISSUED',
            'PAYMENT_APPLIED',
            'INVOICE_PAST_DUE',
            'CREDIT_HOLD_SET',
            'CREDIT_HOLD_RELEASED'
        };
        for (String eventType : eventTypes) {
            Map<String, Object> event = ArTestData.event('evt-1', 'C-1');
            event.put('type', eventType);

            ArEventValidator.Check check = ArEventValidator.check(event);

            Assert.isNull(check.problem, eventType);
            Assert.areEqual('evt-1', check.eventId);
            Assert.areEqual(eventType, check.eventType);
            Assert.areEqual('C-1', check.customerId);
            Assert.areEqual('INV-1', check.invoiceNumber);
            Assert.areEqual(1, check.sequence);
        }
    }

    @IsTest
    static void amountAndDueDateAreOptionalAfterTheInvoiceIsIssued() {
        Map<String, Object> event = ArTestData.event('evt-1', 'C-1');
        event.put('type', 'PAYMENT_APPLIED');
        event.put('openBalance', 0);
        event.remove('amount');
        event.remove('dueDate');

        Assert.isNull(ArEventValidator.check(event).problem);
    }

    @IsTest
    static void acceptsTheLimitsOfEachField() {
        Map<String, Object> event = ArTestData.event('e'.repeat(100), 'C'.repeat(40));
        event.put('invoiceNumber', 'I'.repeat(40));
        event.put('sequence', Long.valueOf('9007199254740991'));
        event.put('openBalance', Decimal.valueOf('999999999999.99'));

        Assert.isNull(ArEventValidator.check(event).problem);
    }

    @IsTest
    static void namesTheFieldThatBreaksARule() {
        assertBad('eventId', null);
        assertBad('eventId', '');
        assertBad('eventId', ' evt-1');
        assertBad('eventId', '#REJ#abc');
        assertBad('eventId', 'e'.repeat(101));
        assertBad('eventId', 17);
        assertBad('type', 'INVOICE_DELETED');
        assertBad('type', 'invoice_issued');
        assertBad('customerId', 'C'.repeat(41));
        assertBad('customerId', null);
        assertBad('invoiceNumber', 'INV 1');
        assertBad('sequence', 0);
        assertBad('sequence', 1.5);
        assertBad('sequence', '2');
        assertBad('sequence', true);
        assertBad('sequence', Long.valueOf('9007199254740992'));
        assertBad('openBalance', null);
        assertBad('openBalance', -0.01);
        assertBad('openBalance', 10.005);
        assertBad('openBalance', '10');
        assertBad('openBalance', Decimal.valueOf('1000000000000'));
        assertBad('amount', null);
        assertBad('amount', -1);
        assertBad('dueDate', null);
        assertBad('dueDate', '31/12/2026');
        assertBad('dueDate', '2026-02-30');
        assertBad('dueDate', 20261231);
    }

    @IsTest
    static void refusesAPropertyTheContractDoesNotName() {
        Map<String, Object> event = ArTestData.event('evt-1', 'C-1');
        event.put('openbalance', 5);

        String problem = ArEventValidator.check(event).problem;

        Assert.isTrue(problem?.contains('openbalance'), problem);
    }

    @IsTest
    static void refusesAnItemThatIsNotAnObject() {
        for (Object item : new List<Object>{ null, 5, 'event', new List<Object>() }) {
            Assert.isNotNull(ArEventValidator.check(item).problem, String.valueOf(item));
        }
    }

    @IsTest
    static void keepsTheReadableValuesOfABadEvent() {
        Map<String, Object> event = ArTestData.event('evt-1', 'C-1');
        event.put('sequence', 'two');

        ArEventValidator.Check check = ArEventValidator.check(event);

        Assert.areEqual('evt-1', check.eventId);
        Assert.areEqual('C-1', check.customerId);
        Assert.isNull(check.sequence);
    }

    private static void assertBad(String field, Object value) {
        Map<String, Object> event = ArTestData.event('evt-1', 'C-1');
        event.put(field, value);

        String problem = ArEventValidator.check(event).problem;

        Assert.isTrue(problem?.startsWith(field + ' '), field + ' = ' + value + ': ' + problem);
    }
}
