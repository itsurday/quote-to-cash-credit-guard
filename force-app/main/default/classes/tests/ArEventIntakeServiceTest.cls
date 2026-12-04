/** Intake behaviour: idempotency, rejections, publishing and limits, run as the integration user. */
@IsTest
private class ArEventIntakeServiceTest {
    @IsTest
    static void newEventsAreAcceptedStoredAndSignalled() {
        User integration = ArTestData.integrationUser();
        ArTestData.sharedCustomer('C-200');
        SpyGateway spy = install();

        List<ArEventIntakeService.EventResult> results = receiveAs(
            integration,
            new List<Object>{
                ArTestData.event('evt-1', 'C-200'),
                ArTestData.event('evt-2', 'C-200')
            }
        );

        Assert.areEqual('ACCEPTED,ACCEPTED', statuses(results));
        Assert.areEqual('evt-1', results[0].eventId);
        Assert.areEqual(1, results[1].index);
        Assert.areEqual(new List<String>{ 'evt-1', 'evt-2' }, spy.signalled);
        List<AR_Event__c> stored = ArTestData.storedEvents();
        Assert.areEqual(2, stored.size());
        Assert.areEqual('ACCEPTED', stored[0].Status__c);
        Assert.areEqual('INVOICE_ISSUED', stored[0].Type__c);
        Assert.areEqual('C-200', stored[0].Customer_Id__c);
        Assert.areEqual('INV-1', stored[0].Invoice_Number__c);
        Assert.areEqual(1, stored[0].Sequence__c);
        Map<String, Object> payload = (Map<String, Object>) JSON.deserializeUntyped(
            stored[0].Payload__c
        );
        Assert.areEqual(1200.50, (Decimal) payload.get('openBalance'));
    }

    @IsTest
    static void theSameBatchPostedTwiceIsAllDuplicateAndPublishesNothing() {
        User integration = ArTestData.integrationUser();
        ArTestData.sharedCustomer('C-201');
        List<Object> batch = new List<Object>{
            ArTestData.event('evt-1', 'C-201'),
            ArTestData.event('evt-2', 'C-201')
        };
        SpyGateway spy = install();
        receiveAs(integration, batch);
        spy.signalled.clear();

        List<ArEventIntakeService.EventResult> second = receiveAs(integration, batch);

        Assert.areEqual('DUPLICATE,DUPLICATE', statuses(second));
        Assert.areEqual(new List<String>(), spy.signalled);
        Assert.areEqual(2, ArTestData.storedEvents().size());
    }

    @IsTest
    static void aDuplicateDoesNotChangeTheStoredEvent() {
        User integration = ArTestData.integrationUser();
        ArTestData.sharedCustomer('C-202');
        receiveAs(integration, new List<Object>{ ArTestData.event('evt-1', 'C-202') });
        AR_Event__c processed = ArTestData.storedEvents()[0];
        processed.Status__c = 'APPLIED';
        update as system processed;
        Map<String, Object> resent = ArTestData.event('evt-1', 'C-202');
        resent.put('openBalance', 1);

        List<ArEventIntakeService.EventResult> results = receiveAs(
            integration,
            new List<Object>{ resent }
        );

        Assert.areEqual('DUPLICATE', statuses(results));
        AR_Event__c stored = ArTestData.storedEvents()[0];
        Assert.areEqual('APPLIED', stored.Status__c);
        Assert.areEqual(processed.Payload__c, stored.Payload__c);
    }

    @IsTest
    static void aRepeatWithinOneBatchIsADuplicate() {
        User integration = ArTestData.integrationUser();
        ArTestData.sharedCustomer('C-203');
        SpyGateway spy = install();

        List<ArEventIntakeService.EventResult> results = receiveAs(
            integration,
            new List<Object>{
                ArTestData.event('evt-1', 'C-203'),
                ArTestData.event('evt-1', 'C-203'),
                // The key is case-sensitive: this is another event.
                ArTestData.event('EVT-1', 'C-203')
            }
        );

        Assert.areEqual('ACCEPTED,DUPLICATE,ACCEPTED', statuses(results));
        Assert.areEqual(new List<String>{ 'evt-1', 'EVT-1' }, spy.signalled);
    }

    @IsTest
    static void anUnknownCustomerIsRejectedAndRecorded() {
        User integration = ArTestData.integrationUser();
        SpyGateway spy = install();

        List<ArEventIntakeService.EventResult> results = receiveAs(
            integration,
            new List<Object>{ ArTestData.event('evt-1', 'C-NONE') }
        );

        Assert.areEqual('REJECTED', statuses(results));
        Assert.areEqual('UNKNOWN_CUSTOMER', results[0].reason);
        Assert.areEqual(new List<String>(), spy.signalled);
        AR_Event__c stored = ArTestData.storedEvents()[0];
        Assert.areEqual('REJECTED', stored.Status__c);
        Assert.isTrue(stored.Reason__c.startsWith('UNKNOWN_CUSTOMER'), stored.Reason__c);
        Assert.areEqual('C-NONE', stored.Customer_Id__c);
    }

    @IsTest
    static void anInvalidPayloadIsRejectedAndRecorded() {
        User integration = ArTestData.integrationUser();
        ArTestData.sharedCustomer('C-204');
        Map<String, Object> bad = ArTestData.event('evt-1', 'C-204');
        bad.put('type', 'X'.repeat(300));
        SpyGateway spy = install();

        List<ArEventIntakeService.EventResult> results = receiveAs(
            integration,
            new List<Object>{ bad, null }
        );

        Assert.areEqual('REJECTED,REJECTED', statuses(results));
        Assert.areEqual('INVALID_PAYLOAD', results[0].reason);
        Assert.isTrue(results[0].detail.startsWith('type '), results[0].detail);
        Assert.isNull(results[1].eventId);
        Assert.areEqual(new List<String>(), spy.signalled);
        List<AR_Event__c> stored = ArTestData.storedEvents();
        Assert.areEqual(2, stored.size());
        for (AR_Event__c row : stored) {
            Assert.areEqual('REJECTED', row.Status__c);
            Assert.isTrue(row.Reason__c.startsWith('INVALID_PAYLOAD: '), row.Reason__c);
        }
    }

    @IsTest
    static void aRejectedEventDoesNotUseUpItsEventId() {
        User integration = ArTestData.integrationUser();
        List<Object> batch = new List<Object>{ ArTestData.event('evt-1', 'C-205') };
        receiveAs(integration, batch);
        ArTestData.sharedCustomer('C-205');

        List<ArEventIntakeService.EventResult> results = receiveAs(integration, batch);

        Assert.areEqual('ACCEPTED', statuses(results));
        Assert.areEqual(2, ArTestData.storedEvents().size(), 'The rejection stays on record');
    }

    @IsTest
    static void aResentBadEventKeepsOneRecord() {
        User integration = ArTestData.integrationUser();
        Object bad = new Map<String, Object>{ 'eventId' => 'evt-1' };

        List<ArEventIntakeService.EventResult> first = receiveAs(
            integration,
            new List<Object>{ bad, bad }
        );
        List<ArEventIntakeService.EventResult> second = receiveAs(
            integration,
            new List<Object>{ bad }
        );

        Assert.areEqual('REJECTED,REJECTED', statuses(first));
        Assert.areEqual('REJECTED', statuses(second));
        Assert.areEqual(1, ArTestData.storedEvents().size());
    }

    @IsTest
    static void theCustomerIdIsNotCaseSensitive() {
        User integration = ArTestData.integrationUser();
        ArTestData.sharedCustomer('C-ABC');

        List<ArEventIntakeService.EventResult> results = receiveAs(
            integration,
            new List<Object>{ ArTestData.event('evt-1', 'c-abc') }
        );

        Assert.areEqual('ACCEPTED', statuses(results));
    }

    @IsTest
    static void aCustomerTheCallerCannotSeeIsUnknown() {
        User integration = ArTestData.integrationUser();
        ArTestData.unsharedCustomer('C-206');

        List<ArEventIntakeService.EventResult> results = receiveAs(
            integration,
            new List<Object>{ ArTestData.event('evt-1', 'C-206') }
        );

        Assert.areEqual('UNKNOWN_CUSTOMER', results[0].reason);
    }

    @IsTest
    static void aUserWithoutThePermissionSetGetsAnErrorNotData() {
        User nobody = ArTestData.userWithoutAccess();
        ArTestData.sharedCustomer('C-207');

        try {
            receiveAs(nobody, new List<Object>{ ArTestData.event('evt-1', 'C-207') });
            Assert.fail('Expected a field access error');
        } catch (QueryException expected) {
            Assert.isTrue(
                expected.getMessage().contains('AR_Customer_Id__c'),
                expected.getMessage()
            );
        }
        Assert.areEqual(0, ArTestData.storedEvents().size());
    }

    @IsTest
    static void aFailedWriteStoresNothingSoTheSenderCanRetry() {
        assertNothingKept(new FailingGateway(true));
    }

    @IsTest
    static void aFailedPublishStoresNothingSoTheSenderCanRetry() {
        assertNothingKept(new FailingGateway(false));
    }

    @IsTest
    static void twoHundredEventsStayWellWithinGovernorLimits() {
        User integration = ArTestData.integrationUser();
        for (Integer i = 0; i < 50; i++) {
            ArTestData.sharedCustomer('C-B' + i);
        }
        List<Object> batch = new List<Object>();
        for (Integer i = 0; i < 200; i++) {
            batch.add(ArTestData.event('bulk-' + i, 'C-B' + Math.mod(i, 50)));
        }
        SpyGateway spy = install();
        List<ArEventIntakeService.EventResult> results;
        Integer queries;
        Integer statements;

        System.runAs(integration) {
            Test.startTest();
            results = ArEventIntakeService.receive(batch);
            queries = Limits.getQueries();
            statements = Limits.getDmlStatements();
            Test.stopTest();
        }

        Assert.areEqual(200, results.size());
        for (ArEventIntakeService.EventResult result : results) {
            Assert.areEqual('ACCEPTED', result.status);
        }
        Assert.areEqual(200, spy.signalled.size());
        Assert.areEqual(1, queries, 'One query for the whole batch');
        // Savepoint, insert and publish.
        Assert.isTrue(statements <= 3, 'DML statements: ' + statements);

        spy.signalled.clear();
        for (ArEventIntakeService.EventResult result : receiveAs(integration, batch)) {
            Assert.areEqual('DUPLICATE', result.status);
        }
        Assert.areEqual(0, spy.signalled.size());
    }

    private static void assertNothingKept(FailingGateway failing) {
        User integration = ArTestData.integrationUser();
        ArTestData.sharedCustomer('C-208');
        ArEventIntakeService.gateway = failing;

        try {
            receiveAs(integration, new List<Object>{ ArTestData.event('evt-1', 'C-208') });
            Assert.fail('Expected a StorageException');
        } catch (ArEventIntakeService.StorageException expected) {
            Assert.isTrue(
                expected.getMessage().contains('REQUIRED_FIELD_MISSING'),
                expected.getMessage()
            );
        }
        Assert.areEqual(0, ArTestData.storedEvents().size());
    }

    private static SpyGateway install() {
        SpyGateway spy = new SpyGateway();
        ArEventIntakeService.gateway = spy;
        return spy;
    }

    private static List<ArEventIntakeService.EventResult> receiveAs(User user, List<Object> items) {
        List<ArEventIntakeService.EventResult> results;
        System.runAs(user) {
            results = ArEventIntakeService.receive(items);
        }
        return results;
    }

    private static String statuses(List<ArEventIntakeService.EventResult> results) {
        List<String> found = new List<String>();
        for (ArEventIntakeService.EventResult result : results) {
            found.add(result.status);
        }
        return String.join(found, ',');
    }

    /** Does the real work and remembers which events were signalled. */
    private class SpyGateway implements ArEventIntakeService.Gateway {
        private final List<String> signalled = new List<String>();
        private final ArEventIntakeService.Gateway real = new ArEventIntakeService.PlatformGateway();

        public List<Database.SaveResult> store(List<AR_Event__c> rows) {
            return real.store(rows);
        }

        public List<Database.SaveResult> publish(List<AR_Signal__e> signals) {
            for (AR_Signal__e signal : signals) {
                signalled.add(signal.Event_Key__c);
            }
            return real.publish(signals);
        }
    }

    /** Fails the write or the publish with a real platform error, after a real write. */
    private class FailingGateway implements ArEventIntakeService.Gateway {
        private final Boolean failStore;
        private final ArEventIntakeService.Gateway real = new ArEventIntakeService.PlatformGateway();

        private FailingGateway(Boolean failStore) {
            this.failStore = failStore;
        }

        public List<Database.SaveResult> store(List<AR_Event__c> rows) {
            List<Database.SaveResult> results = real.store(rows);
            if (!failStore) {
                return results;
            }
            return Database.insert(
                new List<AR_Event__c>{ new AR_Event__c() },
                false,
                AccessLevel.SYSTEM_MODE
            );
        }

        public List<Database.SaveResult> publish(List<AR_Signal__e> signals) {
            return EventBus.publish(new List<AR_Signal__e>{ new AR_Signal__e() });
        }
    }
}
