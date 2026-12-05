/** Credit rules: the thresholds, the hold override and what is written to the account. */
@IsTest
private class CreditPolicyServiceTest {
    @IsTest
    static void thePastDueAmountIsMeasuredAgainstBothThresholds() {
        Credit_Policy__mdt rules = ArTestData.policy();

        Assert.areEqual('Good', CreditPolicyService.statusFor(null, false, rules));
        Assert.areEqual('Good', CreditPolicyService.statusFor(0, false, rules));
        Assert.areEqual('Good', CreditPolicyService.statusFor(99.99, false, rules));
        Assert.areEqual('Watch', CreditPolicyService.statusFor(100, false, rules));
        Assert.areEqual('Watch', CreditPolicyService.statusFor(999.99, false, rules));
        Assert.areEqual('Hold', CreditPolicyService.statusFor(1000, false, rules));
    }

    @IsTest
    static void aHoldOverridesTheAmount() {
        Assert.areEqual('Hold', CreditPolicyService.statusFor(0, true, ArTestData.policy()));
    }

    @IsTest
    static void aThresholdOfZeroDoesNotFlagAnAccountThatOwesNothing() {
        Credit_Policy__mdt rules = new Credit_Policy__mdt(
            Watch_Past_Due_Amount__c = 0,
            Hold_Past_Due_Amount__c = 0
        );

        Assert.areEqual('Good', CreditPolicyService.statusFor(0, false, rules));
    }

    @IsTest
    static void onlyPastDueInvoicesCountTowardsTheAccount() {
        User integration = ArTestData.integrationUser();
        Account customer = ArTestData.sharedCustomer('C-600');
        CreditPolicyService.policy = ArTestData.policy();
        insert as system new List<Invoice__c>{
            invoice(customer, 'INV-600', 'Past_Due', 600),
            invoice(customer, 'INV-601', 'Past_Due', 500),
            invoice(customer, 'INV-602', 'Open', 5000)
        };

        Map<Id, String> failures = recomputeAs(integration, customer.Id);

        Account credit = ArTestData.creditOf(customer.Id);
        Assert.areEqual(new Map<Id, String>(), failures);
        Assert.areEqual(1100, credit.Past_Due_Amount__c);
        Assert.areEqual('Hold', credit.Credit_Status__c);
        Assert.isFalse(credit.Credit_Hold__c, 'The amount sets the status, not the AR hold flag');
    }

    @IsTest
    static void anExistingHoldSurvivesARecalculation() {
        User integration = ArTestData.integrationUser();
        Account customer = ArTestData.sharedCustomer('C-601');
        customer.Credit_Hold__c = true;
        update as system customer;

        recomputeAs(integration, customer.Id);

        Account credit = ArTestData.creditOf(customer.Id);
        Assert.isTrue(credit.Credit_Hold__c);
        Assert.areEqual('Hold', credit.Credit_Status__c);
        Assert.areEqual(0, credit.Past_Due_Amount__c);
    }

    @IsTest
    static void anUnchangedAccountIsNotWritten() {
        User integration = ArTestData.integrationUser();
        Account customer = ArTestData.sharedCustomer('C-602');
        recomputeAs(integration, customer.Id);
        Integer statements;

        System.runAs(integration) {
            Test.startTest();
            CreditPolicyService.recompute(new Set<Id>{ customer.Id }, new Map<Id, Boolean>());
            statements = Limits.getDmlStatements();
            Test.stopTest();
        }

        Assert.areEqual(0, statements);
    }

    @IsTest
    static void anAccountTheCallerCannotSeeIsReported() {
        User integration = ArTestData.integrationUser();
        Account hidden = ArTestData.unsharedCustomer('C-603');

        Map<Id, String> failures = recomputeAs(integration, hidden.Id);

        Assert.isTrue(failures.containsKey(hidden.Id));
    }

    @IsTest
    static void theDeployedPolicyIsUsedWhenNoneIsGiven() {
        User integration = ArTestData.integrationUser();
        Account customer = ArTestData.sharedCustomer('C-604');
        Decimal holdAt = Credit_Policy__mdt.getInstance('Default').Hold_Past_Due_Amount__c;
        insert as system invoice(customer, 'INV-604', 'Past_Due', holdAt);

        recomputeAs(integration, customer.Id);

        Assert.areEqual('Hold', ArTestData.creditOf(customer.Id).Credit_Status__c);
    }

    private static Invoice__c invoice(
        Account customer,
        String invoiceNumber,
        String status,
        Decimal openBalance
    ) {
        return new Invoice__c(
            Account__c = customer.Id,
            Invoice_Number__c = invoiceNumber,
            Status__c = status,
            Open_Balance__c = openBalance
        );
    }

    private static Map<Id, String> recomputeAs(User user, Id accountId) {
        Map<Id, String> failures;
        System.runAs(user) {
            failures = CreditPolicyService.recompute(
                new Set<Id>{ accountId },
                new Map<Id, Boolean>()
            );
        }
        return failures;
    }
}
