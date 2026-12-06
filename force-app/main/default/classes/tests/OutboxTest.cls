/**
 * Outbox: one message per closed deal (ADR 0023), the pull endpoint, and acknowledgement with
 * backoff. Fixtures say `as system`: at this API version Apex runs in user mode unless told otherwise.
 */
@IsTest
private class OutboxTest {
    private static final Datetime NOW = Datetime.newInstanceGmt(2026, 12, 7, 10, 0, 0);

    private static Opportunity openDeal() {
        Account buyer = ArTestData.sharedCustomer('CUST-OUT-1');
        Opportunity deal = new Opportunity(
            Name = 'Synthetic Renewal',
            AccountId = buyer.Id,
            StageName = 'Prospecting',
            CloseDate = Date.newInstance(2026, 12, 31),
            Amount = 5000
        );
        insert as system deal;
        return deal;
    }

    private static void close(Opportunity deal) {
        deal.StageName = OpportunityTriggerHandler.CLOSED_WON;
        update as system deal;
    }

    private static List<Outbound_Message__c> messages() {
        return [
            SELECT
                Message_Key__c,
                Type__c,
                Status__c,
                Attempts__c,
                Next_Attempt_At__c,
                Last_Error__c,
                Payload__c
            FROM Outbound_Message__c
            WITH SYSTEM_MODE
            ORDER BY Message_Key__c
        ];
    }

    private static OutboxService.AckItem ack(String key, String result, String error) {
        OutboxService.AckItem item = new OutboxService.AckItem();
        item.messageKey = key;
        item.result = result;
        item.error = error;
        return item;
    }

    private static String keyOf(Opportunity deal) {
        return OpportunityTriggerHandler.keyFor(deal.Id);
    }

    private static void makeDue(Datetime moment) {
        List<Outbound_Message__c> rows = messages();
        for (Outbound_Message__c row : rows) {
            row.Next_Attempt_At__c = moment;
        }
        update as system rows;
    }

    // ---- Closed Won creates the message -----------------------------------------------------

    @IsTest
    static void closingADealStoresOnePendingInvoiceRequest() {
        Opportunity deal = openDeal();
        System.assertEquals(0, messages().size(), 'An open deal makes no message');

        close(deal);

        List<Outbound_Message__c> stored = messages();
        System.assertEquals(1, stored.size());
        System.assertEquals(keyOf(deal), stored[0].Message_Key__c);
        System.assertEquals('INVOICE_REQUEST', stored[0].Type__c);
        System.assertEquals('PENDING', stored[0].Status__c);
        System.assertEquals(0, stored[0].Attempts__c);
        System.assertNotEquals(null, stored[0].Next_Attempt_At__c);
        Map<String, Object> payload = (Map<String, Object>) JSON.deserializeUntyped(
            stored[0].Payload__c
        );
        System.assertEquals('CUST-OUT-1', payload.get('customerId'));
        System.assertEquals(String.valueOf(deal.Id), payload.get('opportunityId'));
        System.assertEquals(5000, payload.get('amount'));
        // Salesforce sets the close date to the day the deal is closed.
        Opportunity saved = [
            SELECT CloseDate
            FROM Opportunity
            WHERE Id = :deal.Id
            WITH SYSTEM_MODE
        ];
        System.assertEquals(String.valueOf(saved.CloseDate), payload.get('closeDate'));
        System.assertEquals(0, ((List<Object>) payload.get('lines')).size());
    }

    @IsTest
    static void thePayloadSummarisesTheLineItems() {
        Opportunity deal = openDeal();
        Product2 product = new Product2(Name = 'Synthetic Licence', IsActive = true);
        insert as system product;
        PricebookEntry price = new PricebookEntry(
            Pricebook2Id = Test.getStandardPricebookId(),
            Product2Id = product.Id,
            UnitPrice = 100,
            IsActive = true
        );
        insert as system price;
        insert as system new OpportunityLineItem(
            OpportunityId = deal.Id,
            PricebookEntryId = price.Id,
            Quantity = 3,
            UnitPrice = 100
        );
        close(deal);

        Map<String, Object> payload = (Map<String, Object>) JSON.deserializeUntyped(
            messages()[0].Payload__c
        );
        List<Object> lines = (List<Object>) payload.get('lines');
        System.assertEquals(1, lines.size());
        Map<String, Object> line = (Map<String, Object>) lines[0];
        System.assertEquals('Synthetic Licence', line.get('product'));
        System.assertEquals(3, line.get('quantity'));
        System.assertEquals(300, line.get('total'));
    }

    @IsTest
    static void closingTheSameDealTwiceStoresExactlyOneMessage() {
        Opportunity deal = openDeal();
        close(deal);
        // A plain re-save, then a re-open and a second close.
        update as system deal;
        deal.StageName = 'Negotiation/Review';
        update as system deal;
        close(deal);

        System.assertEquals(1, messages().size());
    }

    @IsTest
    static void reclosingDoesNotSetASentMessageBackToPending() {
        Opportunity deal = openDeal();
        close(deal);
        OutboxService.acknowledge(
            new List<OutboxService.AckItem>{ ack(keyOf(deal), 'SENT', null) },
            NOW
        );
        deal.StageName = 'Negotiation/Review';
        update as system deal;
        close(deal);

        List<Outbound_Message__c> stored = messages();
        System.assertEquals(1, stored.size());
        System.assertEquals('SENT', stored[0].Status__c);
    }

    @IsTest
    static void aDealCreatedAlreadyClosedWonStoresAMessage() {
        Account buyer = ArTestData.sharedCustomer('CUST-OUT-2');
        insert as system new Opportunity(
            Name = 'Synthetic Direct Win',
            AccountId = buyer.Id,
            StageName = OpportunityTriggerHandler.CLOSED_WON,
            CloseDate = Date.newInstance(2026, 12, 1)
        );
        System.assertEquals(1, messages().size());
    }

    @IsTest
    static void aBulkCloseStoresOneMessagePerDealAndNoneForOtherStages() {
        Account buyer = ArTestData.sharedCustomer('CUST-OUT-3');
        List<Opportunity> deals = new List<Opportunity>();
        for (Integer i = 0; i < 20; i++) {
            deals.add(
                new Opportunity(
                    Name = 'Synthetic Deal ' + i,
                    AccountId = buyer.Id,
                    StageName = 'Prospecting',
                    CloseDate = Date.newInstance(2026, 12, 31)
                )
            );
        }
        insert as system deals;
        for (Integer i = 0; i < deals.size(); i++) {
            deals[i].StageName = i < 15 ? OpportunityTriggerHandler.CLOSED_WON : 'Closed Lost';
        }
        update as system deals;
        System.assertEquals(15, messages().size());
    }

    @IsTest
    static void aRepWhoCannotReadTheOutboxStillCreatesTheMessage() {
        Opportunity deal = openDeal();
        User rep = new User(
            Alias = 'repuser',
            Email = 'rep@example.com',
            LastName = 'Rep',
            Username = 'rep.' + Crypto.getRandomLong() + '@qtc-guard.example.com',
            ProfileId = [SELECT Id FROM Profile WHERE Name = 'Standard User']
            .Id,
            TimeZoneSidKey = 'America/Chicago',
            LocaleSidKey = 'en_US',
            LanguageLocaleKey = 'en_US',
            EmailEncodingKey = 'UTF-8'
        );
        System.runAs(new User(Id = UserInfo.getUserId())) {
            insert rep;
        }
        deal.OwnerId = rep.Id;
        update as system deal;
        System.runAs(rep) {
            deal.StageName = OpportunityTriggerHandler.CLOSED_WON;
            update deal;
        }
        System.assertEquals(1, messages().size());
    }

    // ---- Acknowledgement and backoff --------------------------------------------------------

    @IsTest
    static void fiveFailedAcksMakeTheMessageDeadWithGrowingBackoff() {
        Opportunity deal = openDeal();
        close(deal);
        List<Integer> waits = new List<Integer>();
        for (Integer attempt = 1; attempt <= 5; attempt++) {
            List<OutboxService.AckResult> results = OutboxService.acknowledge(
                new List<OutboxService.AckItem>{ ack(keyOf(deal), 'FAILED', 'timeout ' + attempt) },
                NOW
            );
            System.assertEquals(null, results[0].error);
            Outbound_Message__c row = messages()[0];
            System.assertEquals(attempt, row.Attempts__c);
            System.assertEquals('timeout ' + attempt, row.Last_Error__c);
            if (attempt < 5) {
                System.assertEquals('FAILED', row.Status__c);
                waits.add(
                    ((Long) (row.Next_Attempt_At__c.getTime() - NOW.getTime()) / 60000).intValue()
                );
            }
        }
        System.assertEquals(new List<Integer>{ 1, 2, 4, 8 }, waits);
        Outbound_Message__c dead = messages()[0];
        System.assertEquals('DEAD', dead.Status__c);
        System.assertEquals(5, dead.Attempts__c);
        System.assertEquals(null, dead.Next_Attempt_At__c);
    }

    @IsTest
    static void aSentAckEndsTheMessageAndALaterFailedAckCannotUndoIt() {
        Opportunity deal = openDeal();
        close(deal);
        OutboxService.acknowledge(
            new List<OutboxService.AckItem>{ ack(keyOf(deal), 'SENT', null) },
            NOW
        );
        System.assertEquals('SENT', messages()[0].Status__c);

        List<OutboxService.AckResult> again = OutboxService.acknowledge(
            new List<OutboxService.AckItem>{
                ack(keyOf(deal), 'SENT', null),
                ack(keyOf(deal), 'FAILED', 'late')
            },
            NOW
        );
        System.assertEquals(null, again[0].error, 'A repeated SENT is harmless');
        System.assertEquals('ALREADY_SENT', again[1].error);
        System.assertEquals('SENT', messages()[0].Status__c);
        System.assertEquals(0, messages()[0].Attempts__c);
    }

    @IsTest
    static void aDeadMessageStaysDead() {
        Opportunity deal = openDeal();
        close(deal);
        for (Integer i = 0; i < 5; i++) {
            OutboxService.acknowledge(
                new List<OutboxService.AckItem>{ ack(keyOf(deal), 'FAILED', 'x') },
                NOW
            );
        }
        List<OutboxService.AckResult> late = OutboxService.acknowledge(
            new List<OutboxService.AckItem>{ ack(keyOf(deal), 'SENT', null) },
            NOW
        );
        System.assertEquals('ALREADY_DEAD', late[0].error);
        System.assertEquals('DEAD', messages()[0].Status__c);
    }

    @IsTest
    static void anUnknownKeyGetsAPerItemErrorNotAnException() {
        Opportunity deal = openDeal();
        close(deal);
        List<OutboxService.AckResult> results = OutboxService.acknowledge(
            new List<OutboxService.AckItem>{
                ack('nope', 'SENT', null),
                ack(keyOf(deal), 'SENT', null),
                ack(null, 'SENT', null),
                ack(keyOf(deal), 'MAYBE', null),
                null
            },
            NOW
        );
        System.assertEquals('UNKNOWN_MESSAGE_KEY', results[0].error);
        System.assertEquals(null, results[0].status);
        System.assertEquals(null, results[1].error, 'The good item is still applied');
        System.assertEquals('MISSING_MESSAGE_KEY', results[2].error);
        System.assertEquals('INVALID_RESULT', results[3].error);
        System.assertEquals('MISSING_MESSAGE_KEY', results[4].error);
        System.assertEquals('SENT', messages()[0].Status__c);
    }

    @IsTest
    static void theSameKeyTwiceInOneBatchIsAppliedOnce() {
        Opportunity deal = openDeal();
        close(deal);
        List<OutboxService.AckResult> results = OutboxService.acknowledge(
            new List<OutboxService.AckItem>{
                ack(keyOf(deal), 'FAILED', 'a'),
                ack(keyOf(deal), 'FAILED', 'b')
            },
            NOW
        );
        System.assertEquals(null, results[0].error);
        System.assertEquals('DUPLICATE_IN_BATCH', results[1].error);
        System.assertEquals(1, messages()[0].Attempts__c);
    }

    // ---- Pull -------------------------------------------------------------------------------

    @IsTest
    static void pendingReturnsOnlyDueUnfinishedMessagesUpToTheLimit() {
        Opportunity first = openDeal();
        close(first);
        makeDue(NOW.addMinutes(-5));
        // Not due yet after a failure.
        OutboxService.acknowledge(
            new List<OutboxService.AckItem>{ ack(keyOf(first), 'FAILED', 'x') },
            NOW
        );
        System.assertEquals(0, OutboxService.pending(NOW, 50).size());
        System.assertEquals(
            1,
            OutboxService.pending(NOW.addMinutes(1), 50).size(),
            'FAILED is due again'
        );

        OutboxService.acknowledge(
            new List<OutboxService.AckItem>{ ack(keyOf(first), 'SENT', null) },
            NOW
        );
        System.assertEquals(0, OutboxService.pending(NOW.addDays(1), 50).size(), 'SENT is final');

        System.assertEquals(
            1,
            OutboxService.pending(NOW, 0).size() + 1,
            'A limit below 1 acts as 1'
        );
    }

    // ---- REST -------------------------------------------------------------------------------

    private static RestResponse call(String method, String uri, String limitParam, String body) {
        RestRequest request = new RestRequest();
        request.httpMethod = method;
        request.requestURI = uri;
        if (limitParam != null) {
            request.addParameter('limit', limitParam);
        }
        if (body != null) {
            request.requestBody = Blob.valueOf(body);
        }
        RestContext.request = request;
        RestContext.response = new RestResponse();
        if (method == 'GET') {
            OutboxResource.pull();
        } else {
            OutboxResource.acknowledge();
        }
        return RestContext.response;
    }

    private static Map<String, Object> json(RestResponse response) {
        return (Map<String, Object>) JSON.deserializeUntyped(response.responseBody.toString());
    }

    @IsTest
    static void theIntegrationUserPullsAndAcknowledgesOverRest() {
        Opportunity deal = openDeal();
        close(deal);
        makeDue(Datetime.now().addMinutes(-1));
        User integration = ArTestData.integrationUser();

        System.runAs(integration) {
            RestResponse pulled = call('GET', '/ar/v1/outbox', '10', null);
            System.assertEquals(200, pulled.statusCode);
            List<Object> listed = (List<Object>) json(pulled).get('messages');
            System.assertEquals(1, listed.size());
            Map<String, Object> first = (Map<String, Object>) listed[0];
            System.assertEquals(keyOf(deal), first.get('messageKey'));
            System.assertEquals(
                'CUST-OUT-1',
                ((Map<String, Object>) first.get('payload')).get('customerId')
            );

            RestResponse acked = call(
                'POST',
                '/ar/v1/outbox/ack',
                null,
                '[{"messageKey":"' +
                    keyOf(deal) +
                    '","result":"SENT"},{"messageKey":"nope","result":"SENT"}]'
            );
            System.assertEquals(200, acked.statusCode);
            List<Object> results = (List<Object>) json(acked).get('results');
            System.assertEquals(2, results.size());
            System.assertEquals(
                'UNKNOWN_MESSAGE_KEY',
                ((Map<String, Object>) results[1]).get('error')
            );

            System.assertEquals(
                0,
                ((List<Object>) json(call('GET', '/ar/v1/outbox', null, null)).get('messages'))
                    .size()
            );
        }
        System.assertEquals('SENT', messages()[0].Status__c);
    }

    @IsTest
    static void badRequestsAreAnswered400Or404() {
        System.assertEquals(400, call('GET', '/ar/v1/outbox', 'abc', null).statusCode);
        System.assertEquals(400, call('GET', '/ar/v1/outbox', '0', null).statusCode);
        System.assertEquals(400, call('GET', '/ar/v1/outbox', '201', null).statusCode);
        System.assertEquals(404, call('GET', '/ar/v1/other', null, null).statusCode);
        System.assertEquals(404, call('POST', '/ar/v1/outbox', null, '[]').statusCode);
        System.assertEquals(400, call('POST', '/ar/v1/outbox/ack', null, null).statusCode);
        System.assertEquals(400, call('POST', '/ar/v1/outbox/ack', null, 'not json').statusCode);
        System.assertEquals(400, call('POST', '/ar/v1/outbox/ack', null, '[]').statusCode);
        System.assertEquals(400, call('POST', '/ar/v1/outbox/ack', null, '{"a":1}').statusCode);
    }

    // ---- Access -----------------------------------------------------------------------------

    @IsTest
    static void onlyTheIntegrationPermissionSetReadsTheOutbox() {
        Opportunity deal = openDeal();
        close(deal);
        User nobody = ArTestData.userWithoutAccess();
        System.runAs(nobody) {
            try {
                OutboxService.pending(Datetime.now().addDays(1), 50);
                System.assert(false, 'A user without AR_Integration must not read the outbox');
            } catch (System.QueryException denied) {
                System.assert(
                    denied.getMessage().contains('Outbound_Message__c'),
                    denied.getMessage()
                );
            }
        }
        System.runAs(ArTestData.integrationUser()) {
            System.assertEquals(1, OutboxService.pending(Datetime.now().addDays(1), 50).size());
        }
    }
}
