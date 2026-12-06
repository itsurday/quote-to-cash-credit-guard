/**
 * The credit gate on a CPQ quote (ADR 0021), exercised as a sales rep. The gate is configuration:
 * formula fields, an approval process and a validation rule on SBQQ__Quote__c. This test is the only
 * Apex that belongs to it, and it exists only in the CPQ org (cpq-app is deployed by setup-cpq.sh).
 * Fixtures say `as system`: at this API version Apex runs in user mode unless told otherwise.
 */
@IsTest
private class CpqQuoteGateTest {
    private static final String REP_PROFILE = 'Standard User';
    private static final String GATE_MESSAGE = 'credit hold';

    @IsTest
    static void quoteShowsTheAccountCreditPosition() {
        User rep = salesRep();
        Id quoteId = quoteFor(rep, 'Hold', 12500, 0);

        System.runAs(rep) {
            SBQQ__Quote__c seen = read(quoteId);
            Assert.areEqual('Hold', seen.Account_Credit_Status__c);
            Assert.areEqual(12500, seen.Account_Past_Due_Amount__c);
        }
    }

    @IsTest
    static void discountAtThePolicyLimitOnAGoodAccountNeedsNoFinance() {
        User rep = salesRep();
        Id quoteId = quoteFor(rep, 'Good', 0, policyLimit());

        System.runAs(rep) {
            Assert.isFalse(read(quoteId).Needs_Finance_Approval__c);
        }
    }

    @IsTest
    static void discountOverThePolicyLimitNeedsFinance() {
        User rep = salesRep();
        Id quoteId = quoteFor(rep, 'Good', 0, policyLimit() + 1);

        System.runAs(rep) {
            Assert.isTrue(read(quoteId).Needs_Finance_Approval__c);
        }
    }

    @IsTest
    static void discountedHoldQuoteRoutesToFinanceOnSubmit() {
        User rep = salesRep();
        Id quoteId = quoteFor(rep, 'Hold', 12500, policyLimit() + 5);

        System.runAs(rep) {
            submit(quoteId);

            SBQQ__Quote__c seen = read(quoteId);
            Assert.areEqual('Pending', seen.Finance_Approval_Status__c);
            Assert.areEqual('Hold', seen.Finance_Reviewed_Credit_Status__c);
            Assert.isFalse(seen.Finance_Approval_Current__c);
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
    }

    @IsTest
    static void holdQuoteCannotBeAcceptedWithoutApproval() {
        User rep = salesRep();
        Id quoteId = quoteFor(rep, 'Hold', 12500, policyLimit() + 5);

        System.runAs(rep) {
            Database.SaveResult result = Database.update(
                new SBQQ__Quote__c(Id = quoteId, SBQQ__Status__c = 'Accepted'),
                false,
                AccessLevel.USER_MODE
            );

            assertGateError(result);
            Assert.areNotEqual('Accepted', read(quoteId).SBQQ__Status__c);
        }
    }

    @IsTest
    static void holdQuoteCannotBeCreatedAsAccepted() {
        User rep = salesRep();
        Id accountId = accountFor(rep, 'Hold', 12500);

        System.runAs(rep) {
            Database.SaveResult result = Database.insert(
                new SBQQ__Quote__c(SBQQ__Account__c = accountId, SBQQ__Status__c = 'Accepted'),
                false,
                AccessLevel.USER_MODE
            );

            assertGateError(result);
        }
    }

    @IsTest
    static void approvedHoldQuoteCanBeAccepted() {
        User rep = salesRep();
        Id quoteId = quoteFor(rep, 'Hold', 12500, policyLimit() + 5);
        System.runAs(rep) {
            submit(quoteId);
        }

        decide(quoteId, 'Approve');

        System.runAs(rep) {
            SBQQ__Quote__c approved = read(quoteId);
            Assert.areEqual('Approved', approved.Finance_Approval_Status__c);
            Assert.isTrue(approved.Finance_Approval_Current__c);

            update as user new SBQQ__Quote__c(Id = quoteId, SBQQ__Status__c = 'Accepted');

            Assert.areEqual('Accepted', read(quoteId).SBQQ__Status__c);
        }
    }

    @IsTest
    static void rejectedHoldQuoteStaysBlocked() {
        User rep = salesRep();
        Id quoteId = quoteFor(rep, 'Hold', 12500, policyLimit() + 5);
        System.runAs(rep) {
            submit(quoteId);
        }

        decide(quoteId, 'Reject');

        System.runAs(rep) {
            Assert.areEqual('Rejected', read(quoteId).Finance_Approval_Status__c);
            assertGateError(
                Database.update(
                    new SBQQ__Quote__c(Id = quoteId, SBQQ__Status__c = 'Accepted'),
                    false,
                    AccessLevel.USER_MODE
                )
            );
        }
    }

    @IsTest
    static void approvalGivenBeforeTheHoldDoesNotCoverIt() {
        User rep = salesRep();
        Id quoteId = quoteFor(rep, 'Watch', 50, policyLimit() + 5);
        System.runAs(rep) {
            submit(quoteId);
        }
        decide(quoteId, 'Approve');

        update as system new Account(
            Id = [SELECT SBQQ__Account__c FROM SBQQ__Quote__c WHERE Id = :quoteId WITH SYSTEM_MODE]
            .SBQQ__Account__c,
            Credit_Status__c = 'Hold'
        );

        System.runAs(rep) {
            Assert.isFalse(read(quoteId).Finance_Approval_Current__c);
            assertGateError(
                Database.update(
                    new SBQQ__Quote__c(Id = quoteId, SBQQ__Status__c = 'Accepted'),
                    false,
                    AccessLevel.USER_MODE
                )
            );
        }
    }

    @IsTest
    static void goodAccountQuoteCanBeAccepted() {
        User rep = salesRep();
        Id quoteId = quoteFor(rep, 'Good', 0, 0);

        System.runAs(rep) {
            update as user new SBQQ__Quote__c(Id = quoteId, SBQQ__Status__c = 'Accepted');

            Assert.areEqual('Accepted', read(quoteId).SBQQ__Status__c);
        }
    }

    @IsTest
    static void repCannotEditTheAccountCreditFields() {
        User rep = salesRep();
        Id quoteId = quoteFor(rep, 'Hold', 12500, 0);
        Id accountId = [
            SELECT SBQQ__Account__c
            FROM SBQQ__Quote__c
            WHERE Id = :quoteId
            WITH SYSTEM_MODE
        ]
        .SBQQ__Account__c;

        System.runAs(rep) {
            assertRefused(new Account(Id = accountId, Credit_Status__c = 'Good'));
            assertRefused(new Account(Id = accountId, Past_Due_Amount__c = 0));
        }

        Assert.areEqual(
            'Hold',
            [SELECT Credit_Status__c FROM Account WHERE Id = :accountId WITH SYSTEM_MODE]
            .Credit_Status__c
        );
    }

    @IsTest
    static void repCannotWriteTheApprovalFields() {
        User rep = salesRep();
        Id quoteId = quoteFor(rep, 'Hold', 12500, policyLimit() + 5);

        System.runAs(rep) {
            assertRefused(
                new SBQQ__Quote__c(Id = quoteId, Finance_Approval_Status__c = 'Approved')
            );
            assertRefused(new SBQQ__Quote__c(Id = quoteId, Finance_Reviewed_Net_Amount__c = 1));
            assertRefused(
                new SBQQ__Quote__c(Id = quoteId, Finance_Reviewed_Credit_Status__c = 'Hold')
            );
        }
    }

    private static Id accountFor(User rep, String creditStatus, Decimal pastDue) {
        Account account = new Account(
            Name = 'Synthetic Buyer ' + Crypto.getRandomInteger(),
            OwnerId = rep.Id,
            Credit_Status__c = creditStatus,
            Past_Due_Amount__c = pastDue
        );
        insert as system account;
        return account.Id;
    }

    /** A quote the rep owns, on an account with the given credit position. */
    private static Id quoteFor(User rep, String creditStatus, Decimal pastDue, Decimal discount) {
        SBQQ__Quote__c quote = new SBQQ__Quote__c(
            SBQQ__Account__c = accountFor(rep, creditStatus, pastDue),
            SBQQ__CustomerDiscount__c = discount,
            OwnerId = rep.Id
        );
        insert as system quote;
        return quote.Id;
    }

    private static User salesRep() {
        User rep = new User(
            Alias = 'cpqrep',
            Email = 'rep@example.com',
            LastName = 'Rep',
            Username = 'cpqrep.' + Crypto.getRandomLong() + '@qtc-guard.example.com',
            ProfileId = [SELECT Id FROM Profile WHERE Name = :REP_PROFILE]
            .Id,
            TimeZoneSidKey = 'America/Chicago',
            LocaleSidKey = 'en_US',
            LanguageLocaleKey = 'en_US',
            EmailEncodingKey = 'UTF-8'
        );
        // Users, licences and assignments are setup objects: keep them in their own context.
        System.runAs(new User(Id = UserInfo.getUserId())) {
            insert rep;
            insert new PermissionSetLicenseAssign(
                AssigneeId = rep.Id,
                PermissionSetLicenseId = [
                    SELECT Id
                    FROM PermissionSetLicense
                    WHERE DeveloperName = 'SalesforceCPQ_CPQStandardPerm'
                ]
                .Id
            );
            List<PermissionSetAssignment> assignments = new List<PermissionSetAssignment>();
            for (PermissionSet granted : [
                SELECT Id
                FROM PermissionSet
                WHERE
                    (Name IN ('SteelBrickCPQPSLAccess', 'SteelBrickCPQUser')
                    AND NamespacePrefix = 'SBQQ')
                    OR Name IN ('CPQ_Quote_Credit_Read', 'Sales_Rep_Credit_Read')
            ]) {
                assignments.add(
                    new PermissionSetAssignment(AssigneeId = rep.Id, PermissionSetId = granted.Id)
                );
            }
            insert assignments;
        }
        return rep;
    }

    private static Decimal policyLimit() {
        return Credit_Policy__mdt.getInstance('Default').Max_Discount_Percent__c;
    }

    private static SBQQ__Quote__c read(Id quoteId) {
        return [
            SELECT
                SBQQ__Status__c,
                Account_Credit_Status__c,
                Account_Past_Due_Amount__c,
                Needs_Finance_Approval__c,
                Finance_Approval_Status__c,
                Finance_Approval_Current__c,
                Finance_Reviewed_Credit_Status__c
            FROM SBQQ__Quote__c
            WHERE Id = :quoteId
            WITH USER_MODE
        ];
    }

    private static void submit(Id quoteId) {
        Approval.ProcessSubmitRequest request = new Approval.ProcessSubmitRequest();
        request.setObjectId(quoteId);
        Assert.isTrue(Approval.process(request).isSuccess(), 'The quote was not submitted');
    }

    private static List<ProcessInstanceWorkitem> workItems(Id quoteId) {
        return [
            SELECT Id, ActorId
            FROM ProcessInstanceWorkitem
            WHERE ProcessInstance.TargetObjectId = :quoteId AND ProcessInstance.Status = 'Pending'
            WITH SYSTEM_MODE
        ];
    }

    /** Decides as the first approver the process asked. */
    private static void decide(Id quoteId, String action) {
        ProcessInstanceWorkitem item = workItems(quoteId)[0];
        Approval.ProcessWorkitemRequest request = new Approval.ProcessWorkitemRequest();
        request.setWorkitemId(item.Id);
        request.setAction(action);
        System.runAs(new User(Id = item.ActorId)) {
            Assert.isTrue(Approval.process(request).isSuccess());
        }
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
            Assert.isTrue(
                expected.getMessage().containsIgnoreCase('inaccessible'),
                expected.getMessage()
            );
        } catch (SecurityException expected) {
            Assert.isTrue(
                expected.getMessage().containsIgnoreCase('inaccessible'),
                expected.getMessage()
            );
        }
    }
}
