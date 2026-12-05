// Removes what replaying the demo fixtures created, so the next replay starts from nothing:
//   sf apex run --file scripts/apex/reset-demo.apex --target-org quote-to-cash-credit-guard
// Only synthetic records: invoices INV-D and INV-X, and the customers AR-D, which stay but lose their
// credit status. Quotes and opportunities are left alone.
List<Case> cases = [SELECT Id FROM Case WHERE Invoice__r.Invoice_Number__c LIKE 'INV-D%'];
delete cases;
List<Entitlement> entitlements = [
    SELECT Id
    FROM Entitlement
    WHERE Account.AR_Customer_Id__c LIKE 'AR-D%'
];
delete entitlements;
List<Invoice__c> invoices = [SELECT Id FROM Invoice__c WHERE Invoice_Number__c LIKE 'INV-D%'];
delete invoices;
// The INV-X events are the two for unknown customers.
String demoInvoices = 'INV-D%';
List<AR_Event__c> events = [
    SELECT Id
    FROM AR_Event__c
    WHERE Invoice_Number__c LIKE :demoInvoices OR Invoice_Number__c LIKE 'INV-X%'
];
delete events;
List<Account> customers = [SELECT Id FROM Account WHERE AR_Customer_Id__c LIKE 'AR-D%'];
for (Account customer : customers) {
    customer.Credit_Hold__c = false;
    customer.Credit_Status__c = null;
    customer.Past_Due_Amount__c = null;
}
update customers;
