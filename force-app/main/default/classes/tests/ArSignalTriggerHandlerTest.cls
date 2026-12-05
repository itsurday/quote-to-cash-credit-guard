/**
 * Delivery: the signal trigger end to end through the test event bus, then retries and checkpoints
 * with a stand-in for the trigger context, which a test cannot steer.
 */
@IsTest
private class ArSignalTriggerHandlerTest {
    @IsTest
    static void aRedeliveredEventChangesNothing() {
        Id subscriber = ArTestData.testSubscriber();
        User integration = ArTestData.integrationUser();
        Account customer = ArTestData.customerOwnedBy(subscriber, 'C-500');
        ArTestData.post(
            integration,
            new List<Object>{
                ArTestData.event('e1', 'C-500'),
                ArTestData.change('e2', 'C-500', 'INVOICE_PAST_DUE', 2, 1200.50)
            }
        );
        ArTestData.handEventsTo(subscriber);
        Test.getEventBus().deliver();
        Invoice__c before = ArTestData.invoices()[0];
        Account creditBefore = ArTestData.creditOf(customer.Id);

        EventBus.publish(
            new List<AR_Signal__e>{
                new AR_Signal__e(Event_Key__c = 'e1'),
                new AR_Signal__e(Event_Key__c = 'e2')
            }
        );
        Test.getEventBus().deliver();

        Assert.areEqual('Past_Due', before.Status__c);
        Assert.areEqual(1200.50, creditBefore.Past_Due_Amount__c);
        Assert.areEqual('Watch', creditBefore.Credit_Status__c);
        Assert.areEqual(1, ArTestData.invoices().size());
        Assert.areEqual(before, ArTestData.invoices()[0]);
        Assert.areEqual(creditBefore, ArTestData.creditOf(customer.Id));
        Assert.areEqual('APPLIED', ArTestData.storedEvent('e1').Status__c);
        Assert.areEqual('APPLIED', ArTestData.storedEvent('e2').Status__c);
    }

    @IsTest
    static void aPastDueNoticeThatArrivesAfterThePaymentIsStale() {
        Id subscriber = ArTestData.testSubscriber();
        User integration = ArTestData.integrationUser();
        Account customer = ArTestData.customerOwnedBy(subscriber, 'C-501');
        ArTestData.post(integration, new List<Object>{ ArTestData.event('e1', 'C-501') });
        ArTestData.post(
            integration,
            new List<Object>{ ArTestData.change('e3', 'C-501', 'PAYMENT_APPLIED', 3, 0) }
        );
        ArTestData.post(
            integration,
            new List<Object>{ ArTestData.change('e2', 'C-501', 'INVOICE_PAST_DUE', 2, 1200.50) }
        );
        ArTestData.handEventsTo(subscriber);

        Test.getEventBus().deliver();

        Assert.areEqual('Paid', ArTestData.invoices()[0].Status__c);
        Assert.areEqual('STALE', ArTestData.storedEvent('e2').Status__c);
        Assert.areEqual('Good', ArTestData.creditOf(customer.Id).Credit_Status__c);
    }

    @IsTest
    static void everyEventIsCheckpointedAfterTheWork() {
        User integration = twoStoredEvents('C-502');
        FakeDelivery delivery = new FakeDelivery(0);

        handleAs(integration, delivery);

        Assert.areEqual(new List<String>{ 'e1', 'e2' }, delivery.checkpoints);
        Assert.areEqual('APPLIED', ArTestData.storedEvent('e2').Status__c);
    }

    @IsTest
    static void aLockedRowAsksThePlatformToRetry() {
        User integration = twoStoredEvents('C-503');
        InvoiceLedgerService.store = new LockedStore('UNABLE_TO_LOCK_ROW: unable to obtain lock');
        FakeDelivery delivery = new FakeDelivery(2);

        try {
            handleAs(integration, delivery);
            Assert.fail('Expected a RetryableException');
        } catch (EventBus.RetryableException expected) {
            Assert.isTrue(
                expected.getMessage().contains('UNABLE_TO_LOCK_ROW'),
                expected.getMessage()
            );
        }
        Assert.areEqual(new List<String>(), delivery.checkpoints, 'Nothing may be skipped');
        Assert.areEqual('ACCEPTED', ArTestData.storedEvent('e1').Status__c);
    }

    @IsTest
    static void afterThreeRetriesTheEventsFailWithTheReason() {
        User integration = twoStoredEvents('C-504');
        InvoiceLedgerService.store = new LockedStore('UNABLE_TO_LOCK_ROW: unable to obtain lock');
        FakeDelivery delivery = new FakeDelivery(3);

        handleAs(integration, delivery);

        for (String key : new List<String>{ 'e1', 'e2' }) {
            AR_Event__c failed = ArTestData.storedEvent(key);
            Assert.areEqual('FAILED', failed.Status__c);
            Assert.isTrue(failed.Reason__c.startsWith('RETRIES_EXHAUSTED'), failed.Reason__c);
            Assert.isTrue(failed.Reason__c.contains('UNABLE_TO_LOCK_ROW'), failed.Reason__c);
        }
        Assert.areEqual(new List<String>{ 'e1', 'e2' }, delivery.checkpoints);
    }

    @IsTest
    static void anUnexpectedErrorFailsTheEventsAtOnceAndKeepsNoPartialWork() {
        User integration = twoStoredEvents('C-505');
        InvoiceLedgerService.store = new HalfDoneStore();
        FakeDelivery delivery = new FakeDelivery(0);

        handleAs(integration, delivery);

        AR_Event__c failed = ArTestData.storedEvent('e1');
        Assert.areEqual('FAILED', failed.Status__c);
        Assert.isTrue(failed.Reason__c.startsWith('PROCESSING_ERROR'), failed.Reason__c);
        Assert.areEqual(0, ArTestData.invoices().size());
    }

    @IsTest
    static void aFailureThatCannotBeRecordedAsksForARetry() {
        twoStoredEvents('C-506');
        User stranger = ArTestData.userWithoutAccess();
        FakeDelivery delivery = new FakeDelivery(0);

        try {
            handleAs(stranger, delivery);
            Assert.fail('Expected a RetryableException');
        } catch (EventBus.RetryableException expected) {
            Assert.isTrue(
                expected.getMessage().startsWith('FAILURE_NOT_RECORDED'),
                expected.getMessage()
            );
        }
        Assert.areEqual(new List<String>(), delivery.checkpoints, 'Nothing may be skipped');
        Assert.areEqual('ACCEPTED', ArTestData.storedEvent('e1').Status__c);
    }

    private static User twoStoredEvents(String customerId) {
        User integration = ArTestData.integrationUser();
        ArTestData.sharedCustomer(customerId);
        ArTestData.post(
            integration,
            new List<Object>{
                ArTestData.event('e1', customerId),
                ArTestData.change('e2', customerId, 'PAYMENT_APPLIED', 2, 0)
            }
        );
        return integration;
    }

    private static void handleAs(User user, FakeDelivery delivery) {
        ArSignalTriggerHandler.delivery = delivery;
        System.runAs(user) {
            ArSignalTriggerHandler.handle(
                new List<AR_Signal__e>{
                    new AR_Signal__e(Event_Key__c = 'e1'),
                    new AR_Signal__e(Event_Key__c = 'e2')
                }
            );
        }
    }

    private class FakeDelivery implements ArSignalTriggerHandler.Delivery {
        private final Integer attempts;
        private final List<String> checkpoints = new List<String>();

        private FakeDelivery(Integer attempts) {
            this.attempts = attempts;
        }

        public Integer retries() {
            return attempts;
        }

        public void checkpoint(AR_Signal__e signal) {
            checkpoints.add(signal.Event_Key__c);
        }
    }

    private class StandInException extends Exception {
    }

    /** A test cannot hold a row lock against itself, so the query fails as a locked one would. */
    private class LockedStore implements InvoiceLedgerService.Store {
        private final String message;

        private LockedStore(String message) {
            this.message = message;
        }

        public List<Invoice__c> lockInvoices(Set<String> invoiceNumbers) {
            throw new StandInException(message);
        }

        public List<Database.UpsertResult> save(List<Invoice__c> invoices) {
            throw new StandInException(message);
        }
    }

    /** Writes the invoices and then fails, as a fault later in the transaction would. */
    private class HalfDoneStore implements InvoiceLedgerService.Store {
        private final InvoiceLedgerService.Store real = new InvoiceLedgerService.PlatformStore();

        public List<Invoice__c> lockInvoices(Set<String> invoiceNumbers) {
            return real.lockInvoices(invoiceNumbers);
        }

        public List<Database.UpsertResult> save(List<Invoice__c> invoices) {
            real.save(invoices);
            throw new StandInException('something broke');
        }
    }
}
