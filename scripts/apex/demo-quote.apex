// Gives the showcase customer (on credit hold after the demo replay) a quote with a 20% discount,
// ready to submit for Finance approval:
//   sf apex run --file scripts/apex/demo-quote.apex --target-org quote-to-cash-credit-guard
// Synthetic data only. Running it again replaces the quote it made before.
String quoteName = 'Demo quote - 20% discount';
String productName = 'Synthetic Sponsored Listing';

Opportunity deal = [
    SELECT Id, Pricebook2Id
    FROM Opportunity
    WHERE Account.AR_Customer_Id__c = 'AR-D001'
    ORDER BY CreatedDate
    LIMIT 1
];
List<Quote> previous = [SELECT Id FROM Quote WHERE Name = :quoteName AND OpportunityId = :deal.Id];
delete previous;

Id standardBook = [SELECT Id FROM Pricebook2 WHERE IsStandard = TRUE].Id;
update new Pricebook2(Id = standardBook, IsActive = true);
List<PricebookEntry> entries = [
    SELECT Id
    FROM PricebookEntry
    WHERE Pricebook2Id = :standardBook AND Product2.Name = :productName
    LIMIT 1
];
if (entries.isEmpty()) {
    Product2 product = new Product2(Name = productName, IsActive = true);
    insert product;
    entries.add(
        new PricebookEntry(
            Pricebook2Id = standardBook,
            Product2Id = product.Id,
            UnitPrice = 1000,
            IsActive = true
        )
    );
    insert entries;
}
if (deal.Pricebook2Id == null) {
    update new Opportunity(Id = deal.Id, Pricebook2Id = standardBook);
}

Quote offer = new Quote(Name = quoteName, OpportunityId = deal.Id, Pricebook2Id = standardBook);
insert offer;
insert new QuoteLineItem(
    QuoteId = offer.Id,
    PricebookEntryId = entries[0].Id,
    Quantity = 10,
    UnitPrice = 1000,
    Discount = 20
);
