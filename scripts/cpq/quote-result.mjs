// Reads the prices out of the quote model that the CPQ calculator returns.

/** The net amount of the quote and the prices of its lines. Throws if anything is not priced. */
export function readPrices(model) {
  const items = model.lineItems ?? [];
  if (items.length === 0) throw new Error("The quote model has no quote lines");
  const netAmount = model.record.SBQQ__NetAmount__c;
  if (typeof netAmount !== "number") throw new Error("The quote model has no net amount");
  const lines = items.map(({ record }, index) => {
    if (typeof record.SBQQ__NetPrice__c !== "number") {
      throw new Error(`Quote line ${index + 1} has no net price`);
    }
    return {
      quantity: record.SBQQ__Quantity__c,
      listPrice: record.SBQQ__ListPrice__c,
      netPrice: record.SBQQ__NetPrice__c
    };
  });
  return { netAmount, lines };
}
