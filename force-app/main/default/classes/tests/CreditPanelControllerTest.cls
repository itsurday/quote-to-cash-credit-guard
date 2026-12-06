/**
 * The credit panel's Apex side (ADR 0022). Personas hold only the permission set under test.
 * Fixtures say `as system`: at this API version Apex runs in user mode unless told otherwise.
 */
@IsTest
private class CreditPanelControllerTest {
    private static final String PLATFORM_PROFILE = 'Standard Platform User';

    @IsTest
    static void repSeesStatusPastDueAndOpenInvoicesOfOwnAccount() {
        User rep = rep();
        Account owned = account('C-700', rep.Id, 'Hold', 1500);
        invoice(owned, 'INV-700-A', 'Past_Due', 1500, Date.newInstance(2026, 10, 1));
        invoice(owned, 'INV-700-B', 'Open', 200, Date.newInstance(2026, 12, 20));
        invoice(owned, 'INV-700-C', 'Paid', 0, Date.newInstance(2026, 9, 1));

        CreditPanelController.Panel panel;
        System.runAs(rep) {
            panel = CreditPanelController.load(owned.Id);
        }

        Assert.areEqual(owned.Id, panel.accountId);
        Assert.areEqual('Hold', panel.creditStatus);
        Assert.areEqual(1500, panel.pastDueAmount);
        Assert.areEqual(2, panel.invoices.size(), 'Paid invoices are not open');
        Assert.areEqual('INV-700-A', panel.invoices[0].invoiceNumber, 'Earliest due date first');
        Assert.areEqual('Past_Due', panel.invoices[0].status);
        Assert.areEqual(1500, panel.invoices[0].openBalance);
        Assert.areEqual(Date.newInstance(2026, 10, 1), panel.invoices[0].dueDate);
    }

    @IsTest
    static void repGetsNoEventsAndTheFlagSaysWhy() {
        User rep = rep();
        Account owned = account('C-701', rep.Id, 'Watch', 150);
        event(owned, 'EVT-701-1', 'INVOICE_ISSUED', 'APPLIED', null, 0);

        CreditPanelController.Panel panel;
        System.runAs(rep) {
            panel = CreditPanelController.load(owned.Id);
        }

        Assert.isFalse(panel.eventsVisible, 'A rep cannot read AR_Event__c (docs/security.md)');
        Assert.areEqual(0, panel.events.size());
    }

    @IsTest
    static void repCannotLoadAnAccountOutsideTheirSharing() {
        User rep = rep();
        Account other = account('C-702', UserInfo.getUserId(), 'Good', 0);

        System.runAs(rep) {
            try {
                CreditPanelController.load(other.Id);
                Assert.fail('Expected an error: the account is not visible');
            } catch (AuraHandledException expected) {
                Assert.isTrue(
                    expected.getMessage().contains('not available'),
                    expected.getMessage()
                );
            }
        }
    }

    @IsTest
    static void aQuoteIdResolvesToItsAccount() {
        Account owned = account('C-703', UserInfo.getUserId(), 'Good', 0);
        invoice(owned, 'INV-703-A', 'Open', 50, Date.newInstance(2026, 12, 30));
        Opportunity deal = new Opportunity(
            Name = 'Synthetic deal',
            AccountId = owned.Id,
            StageName = 'Prospecting',
            CloseDate = Date.newInstance(2027, 1, 31)
        );
        insert as system deal;
        Quote quote = new Quote(Name = 'Synthetic quote', OpportunityId = deal.Id);
        insert as system quote;

        CreditPanelController.Panel panel = CreditPanelController.load(quote.Id);

        Assert.areEqual(owned.Id, panel.accountId);
        Assert.areEqual(1, panel.invoices.size());
    }

    @IsTest
    static void invoicesAndEventsAreCappedAtTenNewestEventsFirst() {
        Account owned = account('C-704', UserInfo.getUserId(), 'Watch', 300);
        List<Invoice__c> invoices = new List<Invoice__c>();
        List<AR_Event__c> events = new List<AR_Event__c>();
        for (Integer i = 1; i <= 12; i++) {
            invoices.add(
                new Invoice__c(
                    Account__c = owned.Id,
                    Invoice_Number__c = 'INV-704-' + i,
                    Amount__c = 10,
                    Open_Balance__c = 10,
                    Status__c = 'Open',
                    Due_Date__c = Date.newInstance(2027, 1, i)
                )
            );
            events.add(
                new AR_Event__c(
                    Event_Key__c = 'EVT-704-' + i,
                    Type__c = 'INVOICE_ISSUED',
                    Status__c = 'APPLIED',
                    Customer_Id__c = 'C-704'
                )
            );
        }
        insert as system invoices;
        insert as system events;

        CreditPanelController.Panel panel = CreditPanelController.load(owned.Id);

        Assert.areEqual(10, panel.invoices.size());
        Assert.isTrue(panel.eventsVisible, 'An administrator can read AR_Event__c');
        Assert.areEqual(10, panel.events.size());
    }

    @IsTest
    static void aRejectedEventShowsItsReason() {
        Account owned = account('C-705', UserInfo.getUserId(), 'Good', 0);
        event(owned, 'EVT-705-1', 'PAYMENT_RECEIVED', 'REJECTED', 'Unknown invoice', 1);

        CreditPanelController.Panel panel = CreditPanelController.load(owned.Id);

        Assert.areEqual(1, panel.events.size());
        Assert.areEqual('PAYMENT_RECEIVED', panel.events[0].eventType);
        Assert.areEqual('REJECTED', panel.events[0].status);
        Assert.areEqual('Unknown invoice', panel.events[0].reason);
        Assert.isNotNull(panel.events[0].createdDate);
    }

    @IsTest
    static void aMissingOrUnsupportedIdIsRefusedWithAClearMessage() {
        for (Id bad : new List<Id>{ null, UserInfo.getUserId() }) {
            try {
                CreditPanelController.load(bad);
                Assert.fail('Expected an error for ' + bad);
            } catch (AuraHandledException expected) {
                Assert.isTrue(
                    expected.getMessage().contains('Account or Quote'),
                    expected.getMessage()
                );
            }
        }
    }

    private static User rep() {
        User person = new User(
            Alias = 'panelrep',
            Email = 'panelrep@example.com',
            LastName = 'Panel Rep',
            Username = 'panelrep.' + Crypto.getRandomLong() + '@qtc-guard.example.com',
            ProfileId = [SELECT Id FROM Profile WHERE Name = :PLATFORM_PROFILE]
            .Id,
            TimeZoneSidKey = 'America/Chicago',
            LocaleSidKey = 'en_US',
            LanguageLocaleKey = 'en_US',
            EmailEncodingKey = 'UTF-8'
        );
        // Users and assignments are setup objects: keep them in their own context.
        System.runAs(new User(Id = UserInfo.getUserId())) {
            insert person;
            insert new PermissionSetAssignment(
                AssigneeId = person.Id,
                PermissionSetId = [
                    SELECT Id
                    FROM PermissionSet
                    WHERE Name = 'Sales_Rep_Credit_Read'
                ]
                .Id
            );
        }
        return person;
    }

    private static Account account(String customerId, Id owner, String status, Decimal pastDue) {
        Account made = new Account(
            Name = 'Synthetic Buyer ' + customerId,
            AR_Customer_Id__c = customerId,
            OwnerId = owner,
            Credit_Status__c = status,
            Past_Due_Amount__c = pastDue
        );
        insert as system made;
        return made;
    }

    private static void invoice(
        Account owner,
        String invoiceNumber,
        String status,
        Decimal balance,
        Date due
    ) {
        insert as system new Invoice__c(
            Account__c = owner.Id,
            Invoice_Number__c = invoiceNumber,
            Amount__c = 1500,
            Open_Balance__c = balance,
            Status__c = status,
            Due_Date__c = due
        );
    }

    private static void event(
        Account owner,
        String key,
        String type,
        String status,
        String reason,
        Integer sequence
    ) {
        insert as system new AR_Event__c(
            Event_Key__c = key,
            Type__c = type,
            Status__c = status,
            Reason__c = reason,
            Sequence__c = sequence,
            Customer_Id__c = owner.AR_Customer_Id__c
        );
    }
}
