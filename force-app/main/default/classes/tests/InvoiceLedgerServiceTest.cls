/** Ledger rules: ordering, redelivery, what each event type does and what is refused. */
@IsTest
private class InvoiceLedgerServiceTest {
    @IsTest
    static void anIssuedInvoiceIsCreatedFromTheEvent() {
        User integration = ArTestData.integrationUser();
        Account customer = ArTestData.sharedCustomer('C-400');
        ArTestData.post(integration, new List<Object>{ ArTestData.event('e1', 'C-400') });

        applyAs(integration, new List<String>{ 'e1' });

        Invoice__c invoice = ArTestData.invoices()[0];
        Assert.areEqual('INV-1', invoice.Invoice_Number__c);
        Assert.areEqual(customer.Id, invoice.Account__c);
        Assert.areEqual(1200.50, invoice.Amount__c);
        Assert.areEqual(1200.50, invoice.Open_Balance__c);
        Assert.areEqual(Date.newInstance(2026, 12, 31), invoice.Due_Date__c);
        Assert.areEqual('Open', invoice.Status__c);
        Assert.areEqual(1, invoice.Last_Sequence__c);
        Assert.areEqual('APPLIED', ArTestData.storedEvent('e1').Status__c);
    }

    @IsTest
    static void applyingTheSameEventAgainChangesNothing() {
        User integration = ArTestData.integrationUser();
        ArTestData.sharedCustomer('C-401');
        ArTestData.post(integration, new List<Object>{ ArTestData.event('e1', 'C-401') });
        applyAs(integration, new List<String>{ 'e1' });
        Integer statements;

        System.runAs(integration) {
            Test.startTest();
            InvoiceLedgerService.apply(new List<String>{ 'e1', 'e1' });
            statements = Limits.getDmlStatements();
            Test.stopTest();
        }

        Assert.areEqual(0, statements, 'Nothing is written');
        Assert.areEqual(1, ArTestData.invoices().size());
        Assert.areEqual('APPLIED', ArTestData.storedEvent('e1').Status__c);
    }

    @IsTest
    static void aLateEventIsMarkedStaleAndThePaidInvoiceStaysPaid() {
        User integration = ArTestData.integrationUser();
        Account customer = ArTestData.sharedCustomer('C-402');
        ArTestData.post(
            integration,
            new List<Object>{
                ArTestData.event('e1', 'C-402'),
                ArTestData.change('e3', 'C-402', 'PAYMENT_APPLIED', 3, 0),
                ArTestData.change('e2', 'C-402', 'INVOICE_PAST_DUE', 2, 1200.50)
            }
        );

        applyAs(integration, new List<String>{ 'e1', 'e3', 'e2' });

        Invoice__c invoice = ArTestData.invoices()[0];
        Assert.areEqual('Paid', invoice.Status__c);
        Assert.areEqual(0, invoice.Open_Balance__c);
        Assert.areEqual(3, invoice.Last_Sequence__c);
        Assert.areEqual('APPLIED', ArTestData.storedEvent('e3').Status__c);
        AR_Event__c late = ArTestData.storedEvent('e2');
        Assert.areEqual('STALE', late.Status__c);
        Assert.isTrue(late.Reason__c.contains('sequence'), late.Reason__c);
        Assert.areEqual('Good', ArTestData.creditOf(customer.Id).Credit_Status__c);
    }

    @IsTest
    static void aSecondEventWithTheSameSequenceIsStale() {
        User integration = ArTestData.integrationUser();
        ArTestData.sharedCustomer('C-403');
        ArTestData.post(
            integration,
            new List<Object>{
                ArTestData.event('e1', 'C-403'),
                ArTestData.change('e2', 'C-403', 'PAYMENT_APPLIED', 1, 0)
            }
        );

        applyAs(integration, new List<String>{ 'e1', 'e2' });

        Assert.areEqual('Open', ArTestData.invoices()[0].Status__c);
        Assert.areEqual('STALE', ArTestData.storedEvent('e2').Status__c);
    }

    @IsTest
    static void aPartlyPaidInvoiceStaysPastDueUntilItIsPaid() {
        User integration = ArTestData.integrationUser();
        Account customer = ArTestData.sharedCustomer('C-404');
        CreditPolicyService.policy = ArTestData.policy();
        ArTestData.post(
            integration,
            new List<Object>{
                ArTestData.event('e1', 'C-404'),
                ArTestData.change('e2', 'C-404', 'INVOICE_PAST_DUE', 2, 1200.50),
                ArTestData.change('e3', 'C-404', 'PAYMENT_APPLIED', 3, 400),
                ArTestData.change('e4', 'C-404', 'PAYMENT_APPLIED', 4, 0)
            }
        );

        applyAs(integration, new List<String>{ 'e1', 'e2', 'e3' });
        Invoice__c partly = ArTestData.invoices()[0];
        Account owing = ArTestData.creditOf(customer.Id);
        applyAs(integration, new List<String>{ 'e4' });

        Assert.areEqual('Past_Due', partly.Status__c);
        Assert.areEqual(400, owing.Past_Due_Amount__c);
        Assert.areEqual('Watch', owing.Credit_Status__c);
        Assert.areEqual(1200.50, partly.Amount__c, 'A payment does not clear the invoice total');
        Assert.areEqual('Paid', ArTestData.invoices()[0].Status__c);
        Assert.areEqual('Good', ArTestData.creditOf(customer.Id).Credit_Status__c);
    }

    @IsTest
    static void aPaymentThatArrivesBeforeItsInvoiceIsKept() {
        User integration = ArTestData.integrationUser();
        ArTestData.sharedCustomer('C-405');
        ArTestData.post(
            integration,
            new List<Object>{
                ArTestData.change('e2', 'C-405', 'PAYMENT_APPLIED', 2, 200),
                ArTestData.event('e1', 'C-405')
            }
        );

        applyAs(integration, new List<String>{ 'e2', 'e1' });

        Invoice__c invoice = ArTestData.invoices()[0];
        Assert.areEqual('Open', invoice.Status__c);
        Assert.areEqual(200, invoice.Open_Balance__c);
        Assert.areEqual('STALE', ArTestData.storedEvent('e1').Status__c);
    }

    @IsTest
    static void creditHoldEventsSetAndReleaseTheHold() {
        User integration = ArTestData.integrationUser();
        Account customer = ArTestData.sharedCustomer('C-406');
        CreditPolicyService.policy = ArTestData.policy();
        ArTestData.post(
            integration,
            new List<Object>{
                ArTestData.change('e1', 'C-406', 'CREDIT_HOLD_SET', 1, 50),
                ArTestData.change('e2', 'C-406', 'CREDIT_HOLD_RELEASED', 2, 50)
            }
        );

        applyAs(integration, new List<String>{ 'e1' });
        Account held = ArTestData.creditOf(customer.Id);
        applyAs(integration, new List<String>{ 'e2' });

        Assert.areEqual('Hold', held.Credit_Status__c);
        Assert.isTrue(held.Credit_Hold__c);
        Assert.areEqual('Good', ArTestData.creditOf(customer.Id).Credit_Status__c);
        Assert.areEqual('Open', ArTestData.invoices()[0].Status__c);
    }

    @IsTest
    static void aStaleHoldDoesNotHoldTheAccount() {
        User integration = ArTestData.integrationUser();
        Account customer = ArTestData.sharedCustomer('C-407');
        ArTestData.post(
            integration,
            new List<Object>{
                ArTestData.change('e2', 'C-407', 'CREDIT_HOLD_RELEASED', 2, 0),
                ArTestData.change('e1', 'C-407', 'CREDIT_HOLD_SET', 1, 0)
            }
        );

        applyAs(integration, new List<String>{ 'e2', 'e1' });

        Assert.isFalse(ArTestData.creditOf(customer.Id).Credit_Hold__c);
        Assert.areEqual('STALE', ArTestData.storedEvent('e1').Status__c);
    }

    @IsTest
    static void anEventForAnotherCustomersInvoiceFails() {
        User integration = ArTestData.integrationUser();
        Account owner = ArTestData.sharedCustomer('C-408');
        ArTestData.sharedCustomer('C-409');
        ArTestData.post(
            integration,
            new List<Object>{
                ArTestData.event('e1', 'C-408'),
                ArTestData.change('e2', 'C-409', 'PAYMENT_APPLIED', 2, 0)
            }
        );

        applyAs(integration, new List<String>{ 'e1', 'e2' });

        Assert.areEqual(owner.Id, ArTestData.invoices()[0].Account__c);
        Assert.areEqual('Open', ArTestData.invoices()[0].Status__c);
        AR_Event__c refused = ArTestData.storedEvent('e2');
        Assert.areEqual('FAILED', refused.Status__c);
        Assert.isTrue(refused.Reason__c.startsWith('CUSTOMER_MISMATCH'), refused.Reason__c);
    }

    @IsTest
    static void anEventThatCannotBeReadFailsAloneWithAReason() {
        User integration = ArTestData.integrationUser();
        ArTestData.sharedCustomer('C-410');
        ArTestData.post(integration, new List<Object>{ ArTestData.event('e1', 'C-410') });
        System.runAs(integration) {
            insert as user new AR_Event__c(
                Event_Key__c = 'broken',
                Status__c = 'ACCEPTED',
                Customer_Id__c = 'C-410',
                Invoice_Number__c = 'INV-2',
                Sequence__c = 1,
                Type__c = 'INVOICE_ISSUED',
                Payload__c = 'not json'
            );
        }

        applyAs(integration, new List<String>{ 'broken', 'e1' });

        AR_Event__c broken = ArTestData.storedEvent('broken');
        Assert.areEqual('FAILED', broken.Status__c);
        Assert.isTrue(broken.Reason__c.startsWith('UNREADABLE_EVENT'), broken.Reason__c);
        Assert.areEqual('APPLIED', ArTestData.storedEvent('e1').Status__c);
        Assert.areEqual(1, ArTestData.invoices().size());
    }

    @IsTest
    static void anEventForACustomerThatIsGoneFails() {
        User integration = ArTestData.integrationUser();
        Account customer = ArTestData.sharedCustomer('C-411');
        ArTestData.post(integration, new List<Object>{ ArTestData.event('e1', 'C-411') });
        delete as system customer;

        applyAs(integration, new List<String>{ 'e1' });

        AR_Event__c failed = ArTestData.storedEvent('e1');
        Assert.areEqual('FAILED', failed.Status__c);
        Assert.isTrue(failed.Reason__c.startsWith('UNKNOWN_CUSTOMER'), failed.Reason__c);
    }

    @IsTest
    static void aRefusedInvoiceWriteFailsOnlyItsOwnEvents() {
        User integration = ArTestData.integrationUser();
        ArTestData.sharedCustomer('C-412');
        Map<String, Object> other = ArTestData.event('e2', 'C-412');
        other.put('invoiceNumber', 'INV-2');
        ArTestData.post(integration, new List<Object>{ ArTestData.event('e1', 'C-412'), other });
        InvoiceLedgerService.store = new BrokenStore('INV-1');

        applyAs(integration, new List<String>{ 'e1', 'e2' });

        AR_Event__c failed = ArTestData.storedEvent('e1');
        Assert.areEqual('FAILED', failed.Status__c);
        Assert.isTrue(failed.Reason__c.startsWith('INVOICE_NOT_SAVED'), failed.Reason__c);
        Assert.areEqual('APPLIED', ArTestData.storedEvent('e2').Status__c);
    }

    @IsTest
    static void anInvoiceCreatedByAnotherTransactionAsksForARetry() {
        User integration = ArTestData.integrationUser();
        Account customer = ArTestData.sharedCustomer('C-413');
        ArTestData.post(integration, new List<Object>{ ArTestData.event('e1', 'C-413') });
        InvoiceLedgerService.store = new RacingStore(customer.Id);

        try {
            applyAs(integration, new List<String>{ 'e1' });
            Assert.fail('Expected a TransientException');
        } catch (InvoiceLedgerService.TransientException expected) {
            Assert.isTrue(expected.getMessage().contains('DUPLICATE_VALUE'), expected.getMessage());
        }
    }

    // The collections Flows run inside the invoice write, so their lock errors arrive as Flow errors.
    @IsTest
    static void aRowLockInsideAFlowAsksForARetry() {
        User integration = ArTestData.integrationUser();
        ArTestData.sharedCustomer('C-415');
        ArTestData.post(integration, new List<Object>{ ArTestData.event('e1', 'C-415') });
        InvoiceLedgerService.store = new LockedFlowStore();

        try {
            applyAs(integration, new List<String>{ 'e1' });
            Assert.fail('Expected a TransientException');
        } catch (InvoiceLedgerService.TransientException expected) {
            Assert.isTrue(
                expected.getMessage().contains('UNABLE_TO_LOCK_ROW'),
                expected.getMessage()
            );
        }
    }

    @IsTest
    static void anAccountThatCannotBeWrittenFailsItsEventsWithAReason() {
        User integration = ArTestData.integrationUser();
        Account customer = ArTestData.unsharedCustomer('C-414');
        insert as system new AccountShare(
            AccountId = customer.Id,
            UserOrGroupId = integration.Id,
            AccountAccessLevel = 'Read',
            OpportunityAccessLevel = 'None',
            CaseAccessLevel = 'None'
        );
        Map<String, Object> pastDue = ArTestData.event('e1', 'C-414');
        pastDue.put('type', 'INVOICE_PAST_DUE');
        ArTestData.post(integration, new List<Object>{ pastDue });

        applyAs(integration, new List<String>{ 'e1' });

        AR_Event__c failed = ArTestData.storedEvent('e1');
        Assert.areEqual('FAILED', failed.Status__c);
        Assert.isTrue(failed.Reason__c.startsWith('CREDIT_NOT_UPDATED'), failed.Reason__c);
        Assert.areEqual(1, ArTestData.invoices().size(), 'The ledger entry is kept');
    }

    @IsTest
    static void failingEventsLeavesFinishedOnesAlone() {
        User integration = ArTestData.integrationUser();
        ArTestData.sharedCustomer('C-415');
        ArTestData.post(
            integration,
            new List<Object>{
                ArTestData.event('e1', 'C-415'),
                ArTestData.change('e2', 'C-415', 'PAYMENT_APPLIED', 2, 0)
            }
        );
        applyAs(integration, new List<String>{ 'e1' });

        System.runAs(integration) {
            InvoiceLedgerService.fail(new List<String>{ 'e1', 'e2' }, 'x'.repeat(300));
        }

        Assert.areEqual('APPLIED', ArTestData.storedEvent('e1').Status__c);
        AR_Event__c failed = ArTestData.storedEvent('e2');
        Assert.areEqual('FAILED', failed.Status__c);
        Assert.areEqual(255, failed.Reason__c.length());
    }

    @IsTest
    static void twoHundredEventsCostOneQueryAndOneWritePerCollection() {
        User integration = ArTestData.integrationUser();
        for (Integer i = 0; i < 50; i++) {
            ArTestData.sharedCustomer('C-L' + i);
        }
        List<Object> batch = new List<Object>();
        List<String> keys = new List<String>();
        for (Integer i = 0; i < 200; i++) {
            Integer invoice = Math.mod(i, 50);
            Map<String, Object> payload = ArTestData.event('bulk-' + i, 'C-L' + invoice);
            payload.put('invoiceNumber', 'INV-L' + invoice);
            payload.put('sequence', i / 50 + 1);
            // The last change puts every invoice past due, so that every account has to be written.
            payload.put('type', i < 150 ? 'INVOICE_ISSUED' : 'INVOICE_PAST_DUE');
            batch.add(payload);
            keys.add('bulk-' + i);
        }
        ArTestData.post(integration, batch);
        Integer queries;
        Integer statements;

        System.runAs(integration) {
            Test.startTest();
            InvoiceLedgerService.apply(keys);
            queries = Limits.getQueries();
            statements = Limits.getDmlStatements();
            Test.stopTest();
        }

        // Ledger: events, customers and invoices; then the accounts and their past-due totals.
        // Past-due Flow (ADR 0015): record type, open cases, queue, SLA process and entitlements.
        // Each is one query for the whole batch.
        Assert.areEqual(5 + 5, queries);
        // Ledger: invoices, accounts, events. Flow: entitlements, cases.
        Assert.areEqual(3 + 2, statements);
        List<Invoice__c> invoices = ArTestData.invoices();
        Assert.areEqual(50, invoices.size());
        Assert.areEqual(4, invoices[0].Last_Sequence__c);
    }

    private static void applyAs(User user, List<String> eventKeys) {
        System.runAs(user) {
            InvoiceLedgerService.apply(eventKeys);
        }
    }

    /** Spoils one invoice just before the real write, so the platform refuses that row. */
    private class BrokenStore implements InvoiceLedgerService.Store {
        private final String invoiceNumber;
        private final InvoiceLedgerService.Store real = new InvoiceLedgerService.PlatformStore();

        private BrokenStore(String invoiceNumber) {
            this.invoiceNumber = invoiceNumber;
        }

        public List<Invoice__c> lockInvoices(Set<String> invoiceNumbers) {
            return real.lockInvoices(invoiceNumbers);
        }

        public List<Database.UpsertResult> save(List<Invoice__c> invoices) {
            for (Invoice__c invoice : invoices) {
                if (invoice.Invoice_Number__c == invoiceNumber) {
                    invoice.Account__c = null;
                }
            }
            return real.save(invoices);
        }
    }

    /** Refuses the write the way the platform reports a Flow that could not lock a row. */
    private class LockedFlowStore implements InvoiceLedgerService.Store {
        private final InvoiceLedgerService.Store real = new InvoiceLedgerService.PlatformStore();

        public List<Invoice__c> lockInvoices(Set<String> invoiceNumbers) {
            return real.lockInvoices(invoiceNumbers);
        }

        public List<Database.UpsertResult> save(List<Invoice__c> invoices) {
            String refusal =
                '[{"success":false,"errors":[{"statusCode":"CANNOT_EXECUTE_FLOW_TRIGGER",' +
                '"message":"The flow failed: UNABLE_TO_LOCK_ROW: unable to obtain exclusive ' +
                'access to this record","fields":[]}]}]';
            return (List<Database.UpsertResult>) JSON.deserialize(
                refusal,
                List<Database.UpsertResult>.class
            );
        }
    }

    /** Creates the same invoice between the lock and the write, as a parallel transaction could. */
    private class RacingStore implements InvoiceLedgerService.Store {
        private final Id accountId;
        private final InvoiceLedgerService.Store real = new InvoiceLedgerService.PlatformStore();

        private RacingStore(Id accountId) {
            this.accountId = accountId;
        }

        public List<Invoice__c> lockInvoices(Set<String> invoiceNumbers) {
            return real.lockInvoices(invoiceNumbers);
        }

        public List<Database.UpsertResult> save(List<Invoice__c> invoices) {
            insert as system new Invoice__c(Account__c = accountId, Invoice_Number__c = 'INV-1');
            return real.save(invoices);
        }
    }
}
