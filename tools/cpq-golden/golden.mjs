// The golden-quote check: build each fixture quote in the CPQ org, let CPQ calculate it through the
// Quote API (ADR 0003), compare the prices with the fixture and delete what was created.
// Everything that talks to the org goes through the `org` object, so the logic is tested without one.
import { compareQuote } from "./compare.mjs";

const API = "/services/data/v68.0";
const refuse = (what) => {
  throw new Error(what);
};

/** The composite request that creates an account, a quote and its lines in one all-or-nothing call. */
export function buildCreateRequest(quote, catalogue) {
  const known = (code) =>
    catalogue.products[code] ??
    refuse(`Product ${code} is not in the org. Load the catalogue first.`);
  const requests = [
    {
      method: "POST",
      url: `${API}/sobjects/Account`,
      referenceId: "account",
      body: { Name: `Golden ${quote.name}` }
    },
    {
      method: "POST",
      url: `${API}/sobjects/SBQQ__Quote__c`,
      referenceId: "quote",
      body: {
        SBQQ__Account__c: "@{account.id}",
        SBQQ__Status__c: "Draft",
        SBQQ__PricebookId__c: catalogue.pricebookId,
        SBQQ__PriceBook__c: catalogue.pricebookId
      }
    }
  ];
  quote.lines.forEach((line, index) => {
    const { productId, entryId } = known(line.product);
    const body = {
      SBQQ__Quote__c: "@{quote.id}",
      SBQQ__Product__c: productId,
      SBQQ__PricebookEntryId__c: entryId,
      SBQQ__Quantity__c: line.quantity
    };
    if (index > 0) {
      body.SBQQ__RequiredBy__c = "@{line0.id}";
      body.SBQQ__ProductOption__c =
        catalogue.options[line.product] ?? refuse(`${line.product} is not an option of the bundle`);
    }
    requests.push({
      method: "POST",
      url: `${API}/sobjects/SBQQ__QuoteLine__c`,
      referenceId: `line${index}`,
      body
    });
  });
  return { allOrNone: true, compositeRequest: requests };
}

function describeFailure(part) {
  const errors = Array.isArray(part.body) ? part.body : [];
  const first = errors.find((error) => error.errorCode !== "PROCESSING_HALTED") ?? errors[0];
  return first ? `${first.errorCode}: ${first.message}` : JSON.stringify(part.body);
}

/** The ids to delete later. Throws with the org's own message if any part was refused. */
export function readCreated(answer) {
  const parts =
    answer.compositeResponse ??
    refuse(`Unexpected answer: ${JSON.stringify(answer).slice(0, 500)}`);
  const failed = parts.filter((part) => part.httpStatusCode >= 300);
  if (failed.length > 0) {
    const real =
      failed.find((part) => !String(describeFailure(part)).startsWith("PROCESSING_HALTED")) ??
      failed[0];
    throw new Error(`Creating the quote failed at ${real.referenceId} (${describeFailure(real)})`);
  }
  const id = (name) => parts.find((part) => part.referenceId === name)?.body.id;
  return { accountId: id("account"), quoteId: id("quote") };
}

/** Deleting the quote deletes its lines. The account goes last, it is the parent. */
export function buildDeleteRequest({ accountId, quoteId }) {
  return {
    allOrNone: false,
    compositeRequest: [
      { method: "DELETE", url: `${API}/sobjects/SBQQ__Quote__c/${quoteId}`, referenceId: "quote" },
      { method: "DELETE", url: `${API}/sobjects/Account/${accountId}`, referenceId: "account" }
    ]
  };
}

/** The quote total and the net total of each line, from a calculated quote model. */
export function readPriced(model) {
  if (!model?.record) {
    refuse(`CPQ did not return a quote: ${JSON.stringify(model).slice(0, 500)}`);
  }
  const netAmount = model.record.SBQQ__NetAmount__c;
  if (typeof netAmount !== "number") refuse("The calculated quote has no net amount");
  const lines = (model.lineItems ?? []).map(({ record }) => ({
    product: record.SBQQ__ProductCode__c,
    netTotal: record.SBQQ__NetTotal__c
  }));
  return { netAmount, lines };
}

/**
 * Prices every fixture quote one after the other. A quote that was created is always deleted, also
 * when the calculation throws. Returns one comparison per quote.
 */
export async function runGolden({ fixture, org }) {
  const catalogue = await org.catalogue();
  const results = [];
  for (const quote of fixture.quotes) {
    const created = readCreated(await org.create(buildCreateRequest(quote, catalogue)));
    try {
      const read = await org.read(created.quoteId);
      const calculated = await org.calculate(read);
      results.push(compareQuote(quote, readPriced(calculated)));
    } finally {
      await org.remove(buildDeleteRequest(created));
    }
  }
  return results;
}
