// Shows the CPQ quote credit gate once, then rolls everything back (ADR 0021).
//   sf apex run --file scripts/apex/cpq-gate-demo.apex --target-org qtc-cpq
Savepoint start = Database.setSavepoint();
Account account = new Account(
    Name = 'Synthetic Gate Demo',
    Credit_Status__c = 'Hold',
    Past_Due_Amount__c = 12500
);
insert account;
Decimal limitPercent = Credit_Policy__mdt.getInstance('Default').Max_Discount_Percent__c;
SBQQ__Quote__c quote = new SBQQ__Quote__c(
    SBQQ__Account__c = account.Id,
    SBQQ__CustomerDiscount__c = limitPercent + 5
);
insert quote;
SBQQ__Quote__c seen = [
    SELECT Needs_Finance_Approval__c, Account_Credit_Status__c
    FROM SBQQ__Quote__c
    WHERE Id = :quote.Id
];
System.debug(
    'GATE needs Finance: ' +
        seen.Needs_Finance_Approval__c +
        ', credit status: ' +
        seen.Account_Credit_Status__c
);
Approval.ProcessSubmitRequest request = new Approval.ProcessSubmitRequest();
request.setObjectId(quote.Id);
Approval.ProcessResult result = Approval.process(request);
System.debug(
    'GATE submit: ' +
        result.getInstanceStatus() +
        ', waiting for ' +
        result.getNewWorkitemIds().size() +
        ' approver item(s)'
);
System.debug(
    'GATE status: ' +
    [SELECT Finance_Approval_Status__c FROM SBQQ__Quote__c WHERE Id = :quote.Id]
    .Finance_Approval_Status__c
);
Database.SaveResult accepted = Database.update(
    new SBQQ__Quote__c(Id = quote.Id, SBQQ__Status__c = 'Accepted'),
    false
);
System.debug(
    'GATE accepted without approval: ' +
        accepted.isSuccess() +
        ' - ' +
        (accepted.isSuccess() ? '' : accepted.getErrors()[0].getMessage())
);
Database.rollback(start);
