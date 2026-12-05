// One synthetic CPQ quote with one product and one quote line, for scripts/cpq/price-check.mjs.
// Safe to run again: it reuses the records it finds. For the CPQ scratch org only.
String productCode = 'QTC-CPQ-CHECK';
List<Product2> products = [SELECT Id FROM Product2 WHERE ProductCode = :productCode LIMIT 1];
Product2 product = products.isEmpty()
    ? new Product2(Name = 'Synthetic Price Check Seat', ProductCode = productCode, IsActive = true)
    : products[0];
if (products.isEmpty()) {
    insert product;
}

Id pricebookId = [SELECT Id FROM Pricebook2 WHERE IsStandard = TRUE].Id;
update new Pricebook2(Id = pricebookId, IsActive = true);
List<PricebookEntry> entries = [
    SELECT Id
    FROM PricebookEntry
    WHERE Pricebook2Id = :pricebookId AND Product2Id = :product.Id
];
PricebookEntry entry = entries.isEmpty()
    ? new PricebookEntry(
          Pricebook2Id = pricebookId,
          Product2Id = product.Id,
          UnitPrice = 100,
          IsActive = true
      )
    : entries[0];
if (entries.isEmpty()) {
    insert entry;
}

String accountName = 'Synthetic CPQ Price Check';
List<SBQQ__Quote__c> quotes = [
    SELECT Id
    FROM SBQQ__Quote__c
    WHERE SBQQ__Account__r.Name = :accountName
    ORDER BY CreatedDate
    LIMIT 1
];
if (quotes.isEmpty()) {
    Account account = new Account(Name = accountName);
    insert account;
    SBQQ__Quote__c quote = new SBQQ__Quote__c(
        SBQQ__Account__c = account.Id,
        SBQQ__PriceBook__c = pricebookId,
        SBQQ__PricebookId__c = pricebookId,
        SBQQ__Status__c = 'Draft'
    );
    insert quote;
    insert new SBQQ__QuoteLine__c(
        SBQQ__Quote__c = quote.Id,
        SBQQ__Product__c = product.Id,
        SBQQ__PricebookEntryId__c = entry.Id,
        SBQQ__Quantity__c = 3
    );
    quotes.add(quote);
}
System.debug(LoggingLevel.ERROR, 'CPQ_QUOTE_ID=' + quotes[0].Id);
