/**
 * The quote gate (ADR 0014), exercised as a sales rep. The gate is configuration: formula fields, an
 * approval process and validation rules. These tests are the only Apex that belongs to it.
 * Fixtures say `as system`: at this API version Apex runs in user mode unless told otherwise.
 */
@IsTest
private class QuoteGateTest {
    private static final String REP_PROFILE = 'Standard User';
    private static final String REP_PERMISSION_SET = 'Sales_Rep_Credit_Read';
    private static final String GATE_MESSAGE = 'credit hold';
    private static final Decimal LIST_PRICE = 1000;

    @IsTest
    static void quoteShowsTheAccountCreditPosition() {
        User rep = salesRep();
        Deal deal = dealFor(rep, 'Hold', 12500);

        System.runAs(rep) {
            Id quoteId = deal.quote(0);

            Quote seen = read(quoteId);
            Assert.areEqual('Hold', seen.Account_Credit_Status__c);
            Assert.areEqual(12500, seen.Account_Past_Due_Amount__c);
        }
    }

    @IsTest
    static void discountAtThePolicyLimitNeedsNoApproval() {
        User rep = salesRep();
        Deal deal = dealFor(rep, 'Good', 0);

        System.runAs(rep) {
            Id quoteId = deal.quote(policyLimit());

            Assert.isFalse(read(quoteId).Needs_Finance_Approval__c);
            assertNotSubmitted(quoteId);
        }
    }

    @IsTest
    static void discountOverThePolicyLimitRoutesToFinance() {
        User rep = salesRep();
        Deal deal = dealFor(rep, 'Good', 0);

        System.runAs(rep) {
            Id quoteId = deal.quote(policyLimit() + 1);

            Assert.isTrue(read(quoteId).Needs_Finance_Approval__c);
            submit(quoteId);
            assertWaitingForFinance(quoteId);
        }
    }

    @IsTest
    static void watchAccountRoutesToFinanceWithoutADiscount() {
        User rep = salesRep();
        Deal deal = dealFor(rep, 'Watch', 50);

        System.runAs(rep) {
            Id quoteId = deal.quote(0);

            submit(quoteId);
            assertWaitingForFinance(quoteId);
        }
    }

    @IsTest
    static void discountedHoldQuoteRoutesToFinance() {
        User rep = salesRep();
        Deal deal = dealFor(rep, 'Hold', 12500);

        System.runAs(rep) {
            Id quoteId = deal.quote(20);

            submit(quoteId);

            assertWaitingForFinance(quoteId);
            Quote seen = read(quoteId);
            Assert.areEqual('Hold', seen.Finance_Reviewed_Credit_Status__c);
            Assert.areEqual(800, seen.Finance_Reviewed_Total__c);
            Assert.isFalse(seen.Finance_Approval_Current__c);
        }
    }

    @IsTest
    static void goodAccountQuoteCanBeAcceptedAndSynced() {
        User rep = salesRep();
        Deal deal = dealFor(rep, 'Good', 0);

        System.runAs(rep) {
            Id quoteId = deal.quote(0);

            accept(quoteId);
            deal.sync(quoteId);

            Assert.isTrue(read(quoteId).IsSyncing);
        }
    }

    @IsTest
    static void holdQuoteCannotBeAcceptedWithoutApproval() {
        User rep = salesRep();
        Deal deal = dealFor(rep, 'Hold', 12500);

        System.runAs(rep) {
            Id quoteId = deal.quote(20);

            assertBlocked(new Quote(Id = quoteId, Status = 'Accepted'));
        }
    }

    @IsTest
    static void holdQuoteCannotBeCreatedAsAccepted() {
        User rep = salesRep();
        Deal deal = dealFor(rep, 'Hold', 12500);

        System.runAs(rep) {
            Quote born = deal.draft();
            born.Status = 'Accepted';

            Database.SaveResult result = Database.insert(born, false, AccessLevel.USER_MODE);

            assertGateError(result);
        }
    }

    @IsTest
    static void holdQuoteCannotBeSyncedWithoutApproval() {
        User rep = salesRep();
        Deal deal = dealFor(rep, 'Hold', 12500);

        System.runAs(rep) {
            Id quoteId = deal.quote(20);

            assertBlocked(new Opportunity(Id = deal.opportunityId, SyncedQuoteId = quoteId));
            Assert.isFalse(read(quoteId).IsSyncing);
        }
    }

    @IsTest
    static void holdQuoteCannotBeAcceptedWhileFinanceHasNotDecided() {
        User rep = salesRep();
        Deal deal = dealFor(rep, 'Hold', 12500);

        System.runAs(rep) {
            Id quoteId = deal.quote(20);
            submit(quoteId);

            Database.SaveResult result = Database.update(
                new Quote(Id = quoteId, Status = 'Accepted'),
                false,
                AccessLevel.USER_MODE
            );

            // The submission locks the record; the gate is behind the lock.
            Assert.isFalse(result.isSuccess(), 'A pending quote was accepted');
            Assert.areEqual(StatusCode.ENTITY_IS_LOCKED, result.getErrors()[0].getStatusCode());
        }
    }

    @IsTest
    static void approvedHoldQuoteCanBeAcceptedAndSynced() {
        User rep = salesRep();
        Deal deal = dealFor(rep, 'Hold', 12500);
        Id quoteId;
        System.runAs(rep) {
            quoteId = deal.quote(20);
            submit(quoteId);
        }

        decide(quoteId, 'Approve');

        System.runAs(rep) {
            Quote approved = read(quoteId);
            Assert.areEqual('Approved', approved.Finance_Approval_Status__c);
            Assert.isTrue(approved.Finance_Approval_Current__c);

            accept(quoteId);
            deal.sync(quoteId);

            Assert.isTrue(read(quoteId).IsSyncing);
        }
    }

    @IsTest
    static void rejectedHoldQuoteStaysBlocked() {
        User rep = salesRep();
        Deal deal = dealFor(rep, 'Hold', 12500);
        Id quoteId;
        System.runAs(rep) {
            quoteId = deal.quote(20);
            submit(quoteId);
        }

        decide(quoteId, 'Reject');

        System.runAs(rep) {
            Assert.areEqual('Rejected', read(quoteId).Finance_Approval_Status__c);
            assertBlocked(new Quote(Id = quoteId, Status = 'Accepted'));
        }
    }

    @IsTest
    static void approvalDoesNotCoverAQuoteThatChangedAfterwards() {
        User rep = salesRep();
        Deal deal = dealFor(rep, 'Hold', 12500);
        Id quoteId;
        System.runAs(rep) {
            quoteId = deal.quote(20);
            submit(quoteId);
        }
        decide(quoteId, 'Approve');

        System.runAs(rep) {
            QuoteLineItem line = [
                SELECT Id
                FROM QuoteLineItem
                WHERE QuoteId = :quoteId
                WITH USER_MODE
            ];
            update as user new QuoteLineItem(Id = line.Id, Discount = 60);

            Assert.isFalse(read(quoteId).Finance_Approval_Current__c);
            assertBlocked(new Quote(Id = quoteId, Status = 'Accepted'));
            // The changed quote can go back to Finance.
            submit(quoteId);
            assertWaitingForFinance(quoteId);
        }
    }

    @IsTest
    static void approvalGivenBeforeTheHoldDoesNotCoverIt() {
        User rep = salesRep();
        Deal deal = dealFor(rep, 'Watch', 50);
        Id quoteId;
        System.runAs(rep) {
            quoteId = deal.quote(20);
            submit(quoteId);
        }
        decide(quoteId, 'Approve');

        update as system new Account(Id = deal.accountId, Credit_Status__c = 'Hold');

        System.runAs(rep) {
            Assert.isFalse(read(quoteId).Finance_Approval_Current__c);
            assertBlocked(new Quote(Id = quoteId, Status = 'Accepted'));
        }
    }

    @IsTest
    static void repCannotEditTheAccountCreditStatus() {
        User rep = salesRep();
        Deal deal = dealFor(rep, 'Hold', 12500);

        System.runAs(rep) {
            assertRefused(new Account(Id = deal.accountId, Credit_Status__c = 'Good'));
            assertRefused(new Account(Id = deal.accountId, Past_Due_Amount__c = 0));
        }

        Assert.areEqual(
            'Hold',
            [SELECT Credit_Status__c FROM Account WHERE Id = :deal.accountId WITH SYSTEM_MODE]
            .Credit_Status__c
        );
    }

    @IsTest
    static void repCannotWriteTheApprovalFields() {
        User rep = salesRep();
        Deal deal = dealFor(rep, 'Hold', 12500);

        System.runAs(rep) {
            Id quoteId = deal.quote(20);

            assertRefused(new Quote(Id = quoteId, Finance_Approval_Status__c = 'Approved'));
            assertRefused(new Quote(Id = quoteId, Finance_Reviewed_Total__c = 800));
            assertRefused(new Quote(Id = quoteId, Finance_Reviewed_Subtotal__c = 1000));
            assertRefused(new Quote(Id = quoteId, Finance_Reviewed_Credit_Status__c = 'Hold'));

            Quote forged = deal.draft();
            forged.Finance_Approval_Status__c = 'Approved';
            Database.SaveResult result = Database.insert(forged, false, AccessLevel.USER_MODE);
            Assert.isFalse(result.isSuccess(), 'A rep created a quote that was already approved');
            assertFieldAccessError(result.getErrors()[0].getMessage());
        }
    }

    @IsTest
    static void repCannotApproveTheirOwnSubmission() {
        User rep = salesRep();
        Deal deal = dealFor(rep, 'Hold', 12500);

        System.runAs(rep) {
            Id quoteId = deal.quote(20);
            submit(quoteId);

            String refusal = '';
            try {
                Approval.process(decision(workItems(quoteId)[0].Id, 'Approve'));
            } catch (DmlException expected) {
                refusal = expected.getMessage();
            }

            Assert.isTrue(refusal.contains('INSUFFICIENT_ACCESS'), 'Refusal was: ' + refusal);
            Assert.areEqual('Pending', read(quoteId).Finance_Approval_Status__c);
        }
    }

    @IsTest
    static void acceptedHoldQuoteCannotBeChangedPastItsApproval() {
        User rep = salesRep();
        Deal deal = dealFor(rep, 'Hold', 12500);
        Id quoteId;
        System.runAs(rep) {
            quoteId = deal.quote(20);
            submit(quoteId);
        }
        decide(quoteId, 'Approve');

        System.runAs(rep) {
            accept(quoteId);
            QuoteLineItem line = [
                SELECT Id
                FROM QuoteLineItem
                WHERE QuoteId = :quoteId
                WITH USER_MODE
            ];

            Database.SaveResult result = Database.update(
                new QuoteLineItem(Id = line.Id, Discount = 60),
                false,
                AccessLevel.USER_MODE
            );

            assertGateError(result);
            Assert.areEqual(800, read(quoteId).Finance_Reviewed_Total__c);
        }
    }

    @IsTest
    static void syncedHoldQuoteCannotBeRepricedThroughItsOpportunity() {
        User rep = salesRep();
        Deal deal = dealFor(rep, 'Hold', 12500);
        Id quoteId;
        System.runAs(rep) {
            quoteId = deal.quote(20);
            submit(quoteId);
        }
        decide(quoteId, 'Approve');

        System.runAs(rep) {
            deal.sync(quoteId);
            Id opportunityId = deal.opportunityId;
            OpportunityLineItem line = [
                SELECT Id
                FROM OpportunityLineItem
                WHERE OpportunityId = :opportunityId
                WITH USER_MODE
            ];

            Database.SaveResult result = Database.update(
                new OpportunityLineItem(Id = line.Id, UnitPrice = 400),
                false,
                AccessLevel.USER_MODE
            );

            assertGateError(result);
            Assert.areEqual(800, [SELECT TotalPrice FROM Quote WHERE Id = :quoteId].TotalPrice);
        }
    }

    @IsTest
    static void approvalDoesNotCoverALaterAmountAdjustment() {
        User rep = salesRep();
        Deal deal = dealFor(rep, 'Hold', 12500);
        Id quoteId;
        System.runAs(rep) {
            quoteId = deal.quote(20);
            submit(quoteId);
        }
        decide(quoteId, 'Approve');

        System.runAs(rep) {
            // A negative charge lowers what the customer pays without touching the discount.
            update as user new Quote(Id = quoteId, ShippingHandling = -300);

            Assert.isFalse(read(quoteId).Finance_Approval_Current__c);
            assertBlocked(new Quote(Id = quoteId, Status = 'Accepted'));
        }
    }

    @IsTest
    static void repCannotCarryAnAcceptedQuoteOntoAHeldAccount() {
        User rep = salesRep();
        Deal good = dealFor(rep, 'Good', 0);
        Deal held = dealFor(rep, 'Hold', 12500);

        System.runAs(rep) {
            accept(good.quote(20));

            assertBlocked(new Opportunity(Id = good.opportunityId, AccountId = held.accountId));
        }
    }

    @IsTest
    static void recalledHoldQuoteStaysBlocked() {
        User rep = salesRep();
        Deal deal = dealFor(rep, 'Hold', 12500);

        System.runAs(rep) {
            Id quoteId = deal.quote(20);
            submit(quoteId);

            Assert.isTrue(
                Approval.process(decision(workItems(quoteId)[0].Id, 'Removed')).isSuccess()
            );

            Assert.areEqual('Not Submitted', read(quoteId).Finance_Approval_Status__c);
            assertBlocked(new Quote(Id = quoteId, Status = 'Accepted'));
        }
    }

    /** One account, its opportunity and the price entry the rep quotes from. */
    private class Deal {
        private Id accountId;
        private Id opportunityId;
        private Id priceEntryId;

        private Quote draft() {
            return new Quote(
                Name = 'Synthetic Quote',
                OpportunityId = opportunityId,
                Pricebook2Id = Test.getStandardPricebookId()
            );
        }

        /** A one-line quote at the list price with the given line discount, built by the caller. */
        private Id quote(Decimal discountPercent) {
            Quote created = draft();
            insert as user created;
            insert as user new QuoteLineItem(
                QuoteId = created.Id,
                PricebookEntryId = priceEntryId,
                Quantity = 1,
                UnitPrice = LIST_PRICE,
                Discount = discountPercent
            );
            return created.Id;
        }

        private void sync(Id quoteId) {
            update as user new Opportunity(Id = opportunityId, SyncedQuoteId = quoteId);
        }
    }

    private static Deal dealFor(User rep, String creditStatus, Decimal pastDue) {
        Account account = new Account(
            Name = 'Synthetic Buyer ' + Crypto.getRandomInteger(),
            OwnerId = rep.Id,
            Credit_Status__c = creditStatus,
            Past_Due_Amount__c = pastDue
        );
        insert as system account;
        Opportunity opportunity = new Opportunity(
            Name = 'Synthetic Renewal',
            AccountId = account.Id,
            OwnerId = rep.Id,
            StageName = 'Prospecting',
            CloseDate = Date.today().addDays(30),
            Pricebook2Id = Test.getStandardPricebookId()
        );
        insert as system opportunity;
        // A test starts with the standard price book inactive, and a quote on it cannot be synced.
        update as system new Pricebook2(Id = Test.getStandardPricebookId(), IsActive = true);
        Product2 product = new Product2(Name = 'Synthetic Ad Package', IsActive = true);
        insert as system product;
        PricebookEntry entry = new PricebookEntry(
            Pricebook2Id = Test.getStandardPricebookId(),
            Product2Id = product.Id,
            UnitPrice = LIST_PRICE,
            IsActive = true
        );
        insert as system entry;

        Deal deal = new Deal();
        deal.accountId = account.Id;
        deal.opportunityId = opportunity.Id;
        deal.priceEntryId = entry.Id;
        return deal;
    }

    private static User salesRep() {
        User rep = new User(
            Alias = 'rep',
            Email = 'rep@example.com',
            LastName = 'Rep',
            Username = 'rep.' + Crypto.getRandomLong() + '@qtc-guard.example.com',
            ProfileId = [SELECT Id FROM Profile WHERE Name = :REP_PROFILE]
            .Id,
            TimeZoneSidKey = 'America/Chicago',
            LocaleSidKey = 'en_US',
            LanguageLocaleKey = 'en_US',
            EmailEncodingKey = 'UTF-8'
        );
        // Users and assignments are setup objects: keep them in their own context.
        System.runAs(new User(Id = UserInfo.getUserId())) {
            insert rep;
            insert new PermissionSetAssignment(
                AssigneeId = rep.Id,
                PermissionSetId = [SELECT Id FROM PermissionSet WHERE Name = :REP_PERMISSION_SET]
                .Id
            );
        }
        return rep;
    }

    private static Decimal policyLimit() {
        return Credit_Policy__mdt.getInstance('Default').Max_Discount_Percent__c;
    }

    private static Quote read(Id quoteId) {
        return [
            SELECT
                IsSyncing,
                Account_Credit_Status__c,
                Account_Past_Due_Amount__c,
                Needs_Finance_Approval__c,
                Finance_Approval_Status__c,
                Finance_Approval_Current__c,
                Finance_Reviewed_Total__c,
                Finance_Reviewed_Credit_Status__c
            FROM Quote
            WHERE Id = :quoteId
            WITH USER_MODE
        ];
    }

    private static void accept(Id quoteId) {
        update as user new Quote(Id = quoteId, Status = 'Accepted');
    }

    private static void submit(Id quoteId) {
        Approval.ProcessSubmitRequest request = new Approval.ProcessSubmitRequest();
        request.setObjectId(quoteId);
        Assert.isTrue(Approval.process(request).isSuccess(), 'The quote was not submitted');
    }

    private static void assertNotSubmitted(Id quoteId) {
        Approval.ProcessSubmitRequest request = new Approval.ProcessSubmitRequest();
        request.setObjectId(quoteId);
        try {
            Approval.ProcessResult result = Approval.process(request);
            Assert.fail('Submitted without need: ' + result.getInstanceStatus());
        } catch (DmlException expected) {
            Assert.isTrue(
                expected.getMessage().contains('NO_APPLICABLE_PROCESS'),
                expected.getMessage()
            );
        }
    }

    private static void assertWaitingForFinance(Id quoteId) {
        Assert.areEqual('Pending', read(quoteId).Finance_Approval_Status__c);
        Set<Id> approvers = new Set<Id>();
        for (ProcessInstanceWorkitem item : workItems(quoteId)) {
            approvers.add(item.ActorId);
        }
        Assert.isFalse(approvers.isEmpty(), 'Nobody was asked to approve');
        Assert.areEqual(
            approvers.size(),
            [
                SELECT COUNT()
                FROM PermissionSetAssignment
                WHERE PermissionSet.Name = 'Finance_Approver' AND AssigneeId IN :approvers
                WITH SYSTEM_MODE
            ],
            'Every approver holds Finance_Approver'
        );
    }

    private static List<ProcessInstanceWorkitem> workItems(Id quoteId) {
        return [
            SELECT Id, ActorId
            FROM ProcessInstanceWorkitem
            WHERE ProcessInstance.TargetObjectId = :quoteId AND ProcessInstance.Status = 'Pending'
            WITH SYSTEM_MODE
        ];
    }

    private static Approval.ProcessWorkitemRequest decision(Id workItemId, String action) {
        Approval.ProcessWorkitemRequest request = new Approval.ProcessWorkitemRequest();
        request.setWorkitemId(workItemId);
        request.setAction(action);
        return request;
    }

    /** Decides as the first approver the process asked. */
    private static void decide(Id quoteId, String action) {
        ProcessInstanceWorkitem item = workItems(quoteId)[0];
        System.runAs(new User(Id = item.ActorId)) {
            Assert.isTrue(Approval.process(decision(item.Id, action)).isSuccess());
        }
    }

    private static void assertBlocked(SObject change) {
        assertGateError(Database.update(change, false, AccessLevel.USER_MODE));
    }

    private static void assertGateError(Database.SaveResult result) {
        Assert.isFalse(result.isSuccess(), 'The gate let the change through');
        String message = result.getErrors()[0].getMessage();
        Assert.isTrue(message.containsIgnoreCase(GATE_MESSAGE), message);
    }

    /** The write must fail on field access, not for some other reason. */
    private static void assertRefused(SObject change) {
        try {
            update as user change;
            Assert.fail('The platform allowed the write: ' + change);
        } catch (DmlException expected) {
            assertFieldAccessError(expected.getMessage());
        } catch (SecurityException expected) {
            assertFieldAccessError(expected.getMessage());
        }
    }

    private static void assertFieldAccessError(String message) {
        Assert.isTrue(message.containsIgnoreCase('inaccessible'), message);
    }
}
