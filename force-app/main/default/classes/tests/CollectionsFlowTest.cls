/**
 * The collections case lifecycle (ADR 0015): two record-triggered Flows, the entitlement process and
 * the queue. All of it is configuration; these tests are the only Apex that belongs to it.
 * Fixtures say `as system`: at this API version Apex runs in user mode unless told otherwise.
 */
@IsTest
private class CollectionsFlowTest {
    private static final String RECORD_TYPE = 'Collections';
    private static final String QUEUE = 'Collections';
    private static final String SETTLED_QUEUE = 'Collections_Settled';
    private static final String PROCESS_NAME = 'Collections SLA';
    private static final String FIRST_CONTACT = 'First Contact';
    private static final String RESOLUTION = 'Resolution';

    @IsTest
    static void anInvoiceThatGoesPastDueOpensACaseWithItsServiceLevel() {
        Account customer = ArTestData.unsharedCustomer('C-900');
        Invoice__c invoice = invoice(customer, 'INV-900', 'Open');
        Assert.areEqual(0, cases().size(), 'An open invoice is not a collections matter');

        moveTo(invoice, 'Past_Due');

        Case opened = onlyCase();
        Assert.areEqual(invoice.Id, opened.Invoice__c);
        Assert.areEqual(customer.Id, opened.AccountId);
        Assert.areEqual(RECORD_TYPE, opened.RecordType.DeveloperName);
        Assert.areEqual(queueId(), opened.OwnerId);
        Assert.areEqual(1, routingRequests(opened.Id), 'Omni-Channel has the case to push');
        Assert.isTrue(opened.Subject.contains('INV-900'), opened.Subject);
        Assert.isFalse(opened.IsClosed);
        Assert.areEqual(PROCESS_NAME, opened.Entitlement.SlaProcess.Name);
        Assert.areEqual(customer.Id, opened.Entitlement.AccountId);
        Map<String, CaseMilestone> milestones = milestonesOf(opened.Id);
        Assert.areEqual(new Set<String>{ FIRST_CONTACT, RESOLUTION }, milestones.keySet());
        for (CaseMilestone milestone : milestones.values()) {
            Assert.isNull(milestone.CompletionDate);
            Assert.isNotNull(milestone.TargetDate, 'The timer needs a target');
        }
        Assert.areEqual(240, milestones.get(FIRST_CONTACT).TargetResponseInMins);
        CaseMilestone contact = milestones.get(FIRST_CONTACT);
        // The clock runs in the collections business hours, not around the clock.
        Assert.areEqual(
            240 * 60 * 1000,
            BusinessHours.diff(businessHoursId(), contact.StartDate, contact.TargetDate)
        );
        // Five days of eight business hours.
        Assert.areEqual(2400, milestones.get(RESOLUTION).TargetResponseInMins);
    }

    @IsTest
    static void anInvoiceCreatedPastDueOpensACase() {
        // A past-due notice can arrive before the invoice was ever stored.
        Account customer = ArTestData.unsharedCustomer('C-901');

        invoice(customer, 'INV-901', 'Past_Due');

        Assert.areEqual(1, cases().size());
    }

    @IsTest
    static void aFurtherChangeToAPastDueInvoiceOpensNoSecondCase() {
        Account customer = ArTestData.unsharedCustomer('C-902');
        Invoice__c invoice = invoice(customer, 'INV-902', 'Past_Due');

        invoice.Open_Balance__c = 10;
        update as system invoice;
        // Back to open and past due again, while the first case is still being worked.
        moveTo(invoice, 'Open');
        moveTo(invoice, 'Past_Due');

        Assert.areEqual(1, cases().size());
    }

    @IsTest
    static void theSecondInvoiceOfAnAccountUsesTheSameEntitlement() {
        Account customer = ArTestData.unsharedCustomer('C-903');

        invoice(customer, 'INV-903A', 'Past_Due');
        invoice(customer, 'INV-903B', 'Past_Due');

        List<Case> opened = cases();
        Assert.areEqual(2, opened.size());
        Assert.areEqual(opened[0].EntitlementId, opened[1].EntitlementId);
        Assert.areEqual(1, entitlements().size());
    }

    @IsTest
    static void payingTheInvoiceClosesItsCaseAndCompletesTheMilestones() {
        Account customer = ArTestData.unsharedCustomer('C-904');
        Invoice__c paid = invoice(customer, 'INV-904A', 'Past_Due');
        Invoice__c unpaid = invoice(customer, 'INV-904B', 'Past_Due');

        moveTo(paid, 'Paid');

        Case closed = caseOf(paid.Id);
        Assert.isTrue(closed.IsClosed);
        for (CaseMilestone milestone : milestonesOf(closed.Id).values()) {
            Assert.isNotNull(milestone.CompletionDate, milestone.MilestoneType.Name);
        }
        Case other = caseOf(unpaid.Id);
        Assert.isFalse(other.IsClosed, 'Only the paid invoice is settled');
        for (CaseMilestone milestone : milestonesOf(other.Id).values()) {
            Assert.isNull(milestone.CompletionDate);
        }
    }

    @IsTest
    static void aCasePaidWhileItWaitsLeavesTheOmniChannelQueue() {
        User agent = persona('Collections_Agent', 'Collections_Account_Access');
        Account customer = ArTestData.unsharedCustomer('C-910');
        Invoice__c invoice = invoice(customer, 'INV-910', 'Past_Due');
        Assert.areEqual(1, routingRequests(onlyCase().Id), 'Omni-Channel has the case to push');

        moveTo(invoice, 'Paid');

        Case closed = onlyCase();
        Assert.areEqual(0, routingRequests(closed.Id), 'A settled case must not reach an agent');
        Assert.areEqual(queueId(SETTLED_QUEUE), closed.OwnerId);
        System.runAs(agent) {
            List<Case> seen = [SELECT Id FROM Case WHERE Id = :closed.Id WITH USER_MODE];
            Assert.areEqual(1, seen.size(), 'The team still sees what was settled');
        }
    }

    @IsTest
    static void aCaseAnAgentTookStaysWithThatAgentWhenPaid() {
        User agent = persona('Collections_Agent', 'Collections_Account_Access');
        Account customer = ArTestData.unsharedCustomer('C-911');
        Invoice__c invoice = invoice(customer, 'INV-911', 'Past_Due');
        update as system new Case(Id = onlyCase().Id, OwnerId = agent.Id);

        moveTo(invoice, 'Paid');

        Case closed = onlyCase();
        Assert.isTrue(closed.IsClosed);
        Assert.areEqual(agent.Id, closed.OwnerId);
    }

    @IsTest
    static void aMilestoneTheAgentCompletedKeepsItsDate() {
        Account customer = ArTestData.unsharedCustomer('C-905');
        Invoice__c invoice = invoice(customer, 'INV-905', 'Past_Due');
        CaseMilestone contacted = milestonesOf(onlyCase().Id).get(FIRST_CONTACT);
        Datetime agreed = Datetime.now().addSeconds(1);
        contacted.CompletionDate = agreed;
        update as system contacted;

        moveTo(invoice, 'Paid');

        Assert.areEqual(
            agreed.format('yyyy-MM-dd HH:mm:ss'),
            milestonesOf(onlyCase().Id)
                .get(FIRST_CONTACT)
                .CompletionDate.format('yyyy-MM-dd HH:mm:ss')
        );
    }

    @IsTest
    static void aPaidInvoiceThatNeverWasPastDueTouchesNothing() {
        Account customer = ArTestData.unsharedCustomer('C-906');
        Invoice__c invoice = invoice(customer, 'INV-906', 'Open');

        moveTo(invoice, 'Paid');

        Assert.areEqual(0, cases().size());
    }

    @IsTest
    static void anInvoiceThatGoesPastDueAgainAfterPaymentOpensANewCase() {
        Account customer = ArTestData.unsharedCustomer('C-907');
        Invoice__c invoice = invoice(customer, 'INV-907', 'Past_Due');
        moveTo(invoice, 'Paid');

        moveTo(invoice, 'Past_Due');

        List<Case> all = cases();
        Assert.areEqual(2, all.size());
        Assert.areEqual(1, openCount(all));
    }

    @IsTest
    static void aFullBatchOfPastDueInvoicesStaysWithinTheLimits() {
        List<Account> customers = new List<Account>();
        for (Integer i = 0; i < 50; i++) {
            customers.add(
                new Account(Name = 'Synthetic Buyer ' + i, AR_Customer_Id__c = 'C-B' + i)
            );
        }
        insert as system customers;
        List<Invoice__c> invoices = new List<Invoice__c>();
        for (Integer i = 0; i < 200; i++) {
            invoices.add(unsaved(customers[Math.mod(i, 50)], 'INV-B' + i, 'Open'));
        }
        insert as system invoices;
        for (Invoice__c invoice : invoices) {
            invoice.Status__c = 'Past_Due';
        }

        Test.startTest();
        update as system invoices;
        Integer queries = Limits.getQueries();
        Test.stopTest();

        Assert.areEqual(200, cases().size());
        Assert.isTrue(queries < 30, 'The Flow must not query once per invoice: ' + queries);

        for (Invoice__c invoice : invoices) {
            invoice.Status__c = 'Paid';
            invoice.Open_Balance__c = 0;
        }
        update as system invoices;

        Assert.areEqual(0, openCount(cases()));
        Assert.areEqual(
            0,
            [SELECT COUNT() FROM PendingServiceRouting WITH SYSTEM_MODE],
            'No settled case of a full batch waits for an agent'
        );
    }

    @IsTest
    static void deliveredArEventsOpenAndCloseTheCase() {
        Id subscriber = ArTestData.testSubscriber();
        User integration = ArTestData.integrationUser();
        ArTestData.customerOwnedBy(subscriber, 'C-908');
        ArTestData.post(
            integration,
            new List<Object>{
                ArTestData.event('e1', 'C-908'),
                ArTestData.change('e2', 'C-908', 'INVOICE_PAST_DUE', 2, 1200.50)
            }
        );
        ArTestData.handEventsTo(subscriber);
        Test.getEventBus().deliver();

        Assert.areEqual('APPLIED', ArTestData.storedEvent('e2').Status__c);
        Assert.isFalse(onlyCase().IsClosed);

        ArTestData.post(
            integration,
            new List<Object>{ ArTestData.change('e3', 'C-908', 'PAYMENT_APPLIED', 3, 0) }
        );
        ArTestData.handEventsTo(subscriber);
        EventBus.publish(new AR_Signal__e(Event_Key__c = 'e3'));
        Test.getEventBus().deliver();

        Assert.areEqual('APPLIED', ArTestData.storedEvent('e3').Status__c);
        Assert.isTrue(onlyCase().IsClosed);
    }

    // The Flow names the queue itself. The rule covers cases that people or other channels create.
    @IsTest
    static void theAssignmentRuleSendsAHandMadeCollectionsCaseToTheQueue() {
        Database.DMLOptions options = new Database.DMLOptions();
        options.assignmentRuleHeader.useDefaultRule = true;
        RecordType kind = [
            SELECT Id
            FROM RecordType
            WHERE SobjectType = 'Case' AND DeveloperName = :RECORD_TYPE
            WITH SYSTEM_MODE
        ];
        Case ruled = new Case(RecordTypeId = kind.Id, Subject = 'Raised by hand');
        Case unruled = ruled.clone();

        Database.insert(ruled, options, AccessLevel.SYSTEM_MODE);
        insert as system unruled;

        Map<Id, Case> saved = new Map<Id, Case>(cases());
        Assert.areEqual(queueId(), saved.get(ruled.Id).OwnerId);
        Assert.areNotEqual(
            queueId(),
            saved.get(unruled.Id).OwnerId,
            'Plain DML runs no assignment rule, so the Flow cannot rely on it'
        );
    }

    @IsTest
    static void aCollectionsAgentSeesAndWorksAQueuedCase() {
        User agent = persona('Collections_Agent', 'Collections_Account_Access');
        User outsider = persona('Collections_Agent', null);
        Account customer = ArTestData.unsharedCustomer('C-909');
        invoice(customer, 'INV-909', 'Past_Due');
        Id caseId = onlyCase().Id;

        System.runAs(agent) {
            Case seen = [
                SELECT EntitlementId, Invoice__c, Entitlement.Name
                FROM Case
                WHERE Id = :caseId
                WITH USER_MODE
            ];
            Assert.isNotNull(seen.EntitlementId, 'The agent sees the service level');
            List<CaseMilestone> timers = [
                SELECT TargetDate
                FROM CaseMilestone
                WHERE CaseId = :caseId
                WITH USER_MODE
            ];
            Assert.areEqual(2, timers.size(), 'The agent sees the milestone timers');
            update as user new Case(Id = caseId, Status = 'Working');
        }
        System.runAs(outsider) {
            List<Case> seen = [SELECT Id FROM Case WHERE Id = :caseId WITH USER_MODE];
            Assert.areEqual(0, seen.size(), 'Cases are private to the collections group');
        }

        Assert.areEqual('Working', onlyCase().Status);
    }

    private static Invoice__c unsaved(Account customer, String invoiceNumber, String status) {
        return new Invoice__c(
            Invoice_Number__c = invoiceNumber,
            Account__c = customer.Id,
            Amount__c = 500,
            Open_Balance__c = status == 'Paid' ? 0 : 500,
            Status__c = status
        );
    }

    private static Invoice__c invoice(Account customer, String invoiceNumber, String status) {
        Invoice__c created = unsaved(customer, invoiceNumber, status);
        insert as system created;
        return created;
    }

    private static void moveTo(Invoice__c invoice, String status) {
        invoice.Status__c = status;
        invoice.Open_Balance__c = status == 'Paid' ? 0 : 500;
        update as system invoice;
    }

    private static List<Case> cases() {
        return [
            SELECT
                AccountId,
                OwnerId,
                Subject,
                Status,
                IsClosed,
                Invoice__c,
                EntitlementId,
                Entitlement.AccountId,
                Entitlement.SlaProcess.Name,
                RecordType.DeveloperName
            FROM Case
            WITH SYSTEM_MODE
            ORDER BY CaseNumber
        ];
    }

    private static Case onlyCase() {
        List<Case> found = cases();
        Assert.areEqual(1, found.size(), 'Expected one case');
        return found[0];
    }

    private static Case caseOf(Id invoiceId) {
        for (Case found : cases()) {
            if (found.Invoice__c == invoiceId) {
                return found;
            }
        }
        Assert.fail('No case for invoice ' + invoiceId);
        return null;
    }

    private static Integer openCount(List<Case> found) {
        Integer open = 0;
        for (Case one : found) {
            open += one.IsClosed ? 0 : 1;
        }
        return open;
    }

    private static Map<String, CaseMilestone> milestonesOf(Id caseId) {
        Map<String, CaseMilestone> byName = new Map<String, CaseMilestone>();
        for (CaseMilestone milestone : [
            SELECT CompletionDate, StartDate, TargetDate, TargetResponseInMins, MilestoneType.Name
            FROM CaseMilestone
            WHERE CaseId = :caseId
            WITH SYSTEM_MODE
        ]) {
            byName.put(milestone.MilestoneType.Name, milestone);
        }
        return byName;
    }

    private static List<Entitlement> entitlements() {
        return [SELECT Id FROM Entitlement WITH SYSTEM_MODE];
    }

    private static Integer routingRequests(Id caseId) {
        return [
            SELECT COUNT()
            FROM PendingServiceRouting
            WHERE WorkItemId = :caseId
            WITH SYSTEM_MODE
        ];
    }

    private static Id businessHoursId() {
        BusinessHours hours = [
            SELECT Id
            FROM BusinessHours
            WHERE Name = 'Collections Hours'
            WITH SYSTEM_MODE
        ];
        return hours.Id;
    }

    private static Id queueId() {
        return queueId(QUEUE);
    }

    private static Id queueId(String developerName) {
        Group queue = [
            SELECT Id
            FROM Group
            WHERE DeveloperName = :developerName AND Type = 'Queue'
            WITH SYSTEM_MODE
        ];
        return queue.Id;
    }

    // An agent needs a full licence: cases are not part of the platform licence.
    private static User persona(String permissionSet, String groupName) {
        User person = new User(
            Alias = 'agent',
            Email = 'agent@example.com',
            LastName = 'Agent',
            Username = 'agent.' + Crypto.getRandomLong() + '@qtc-guard.example.com',
            ProfileId = [SELECT Id FROM Profile WHERE Name = 'Minimum Access - Salesforce']
            .Id,
            TimeZoneSidKey = 'America/Chicago',
            LocaleSidKey = 'en_US',
            LanguageLocaleKey = 'en_US',
            EmailEncodingKey = 'UTF-8'
        );
        // Users, assignments and memberships are setup objects: keep them in their own context.
        System.runAs(new User(Id = UserInfo.getUserId())) {
            insert person;
            PermissionSet granted = [SELECT Id FROM PermissionSet WHERE Name = :permissionSet];
            insert new PermissionSetAssignment(
                AssigneeId = person.Id,
                PermissionSetId = granted.Id
            );
            if (groupName != null) {
                Group joined = [
                    SELECT Id
                    FROM Group
                    WHERE DeveloperName = :groupName AND Type = 'Regular'
                ];
                insert new GroupMember(GroupId = joined.Id, UserOrGroupId = person.Id);
            }
        }
        return person;
    }
}
