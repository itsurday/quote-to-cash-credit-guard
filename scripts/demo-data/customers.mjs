// The synthetic customers, their invoices' life stories, and the CRM records seeded for them.
// Every random choice comes from the seeded generator passed in.

const CUSTOMERS = 40;
const INVOICES = 150;
const INVOICES_PER_CUSTOMER = 3;
export const SHOWCASE_PAST_DUE = 12500;
// Positions of the 15 customers that get an opportunity and a quote: a mix of every credit story.
const QUOTED = [0, 1, 2, 5, 6, 7, 14, 16, 17, 18, 19, 20, 21, 22, 23];
const OFFERS = ["Advertising renewal", "Software subscription", "Sponsored listings campaign"];

// How the customer's credit should end up. Everybody not listed here ends Good.
function storyOf(position) {
  if (position === 0) return "showcase";
  if (position <= 4) return "holdByAmount";
  if (position <= 13) return "watch";
  if (position <= 15) return "holdByFlag";
  return position === 16 ? "released" : "good";
}

// Invoices that stay past due. Amounts are in cents and chosen against the default credit policy:
// under 10,000 past due is Watch, 10,000 or more is Hold.
function pastDueInvoices(faker, story, position) {
  const between = (min, max) => faker.number.int({ min, max });
  if (story === "showcase") return [{ plan: "pastDue", cents: SHOWCASE_PAST_DUE * 100 }];
  if (story === "holdByAmount") {
    return [0, 1].map(() => ({ plan: "pastDue", cents: between(600_000, 900_000) }));
  }
  if (story === "watch") {
    const plan = position % 2 === 0 ? "pastDue" : "pastDuePartPaid";
    return [{ plan, cents: between(20_000, 400_000) }];
  }
  return [];
}

export function makeCustomers(faker) {
  const names = faker.helpers.uniqueArray(() => faker.company.name(), CUSTOMERS);
  return names.map((name, position) => ({
    reference: `AccountRef${position + 1}`,
    id: `AR-D${String(position + 1).padStart(3, "0")}`,
    name,
    story: storyOf(position)
  }));
}

// Every customer gets at least three invoices; the rest are spread at random.
function invoiceCounts(faker, customers) {
  const counts = customers.map(() => INVOICES_PER_CUSTOMER);
  for (let spare = INVOICES - CUSTOMERS * INVOICES_PER_CUSTOMER; spare > 0; spare--) {
    counts[faker.number.int({ min: 0, max: CUSTOMERS - 1 })] += 1;
  }
  return counts;
}

// A fixed share of each settled or open plan, in random order.
function otherPlans(faker, count) {
  const plans = ["paid", "paidAfterDue", "open", "paidInTwo", "partPaid"];
  return faker.helpers.shuffle(Array.from({ length: count }, (_, i) => plans[i % plans.length]));
}

export function makeInvoices(faker, customers) {
  const counts = invoiceCounts(faker, customers);
  const overdue = customers.map((customer, i) => pastDueInvoices(faker, customer.story, i));
  const others = counts.reduce((sum, count, i) => sum + count - overdue[i].length, 0);
  const plans = otherPlans(faker, others);
  const invoices = [];
  customers.forEach((customer, position) => {
    const own = [...overdue[position]];
    while (own.length < counts[position]) {
      own.push({ plan: plans.pop(), cents: faker.number.int({ min: 50_000, max: 2_000_000 }) });
    }
    // The hold events travel on the customer's last invoice.
    if (customer.story === "holdByFlag") own.at(-1).hold = ["CREDIT_HOLD_SET"];
    if (customer.story === "released") {
      own.at(-1).hold = ["CREDIT_HOLD_SET", "CREDIT_HOLD_RELEASED"];
    }
    for (const invoice of own) {
      const number = `INV-D${String(invoices.length + 1).padStart(4, "0")}`;
      invoices.push({ ...invoice, number, customerId: customer.id });
    }
  });
  return invoices;
}

const record = (type, referenceId, fields) => ({ attributes: { type, referenceId }, ...fields });

export function makeCrmRecords(faker, customers) {
  const accounts = customers.map((customer) =>
    record("Account", customer.reference, { Name: customer.name, AR_Customer_Id__c: customer.id })
  );
  const opportunities = QUOTED.map((position, i) => {
    const customer = customers[position];
    return record("Opportunity", `OpportunityRef${i + 1}`, {
      Name: `${customer.name} - ${faker.helpers.arrayElement(OFFERS)}`.slice(0, 120),
      AccountId: `@${customer.reference}`,
      StageName: "Proposal/Price Quote",
      CloseDate: `2027-01-${String(faker.number.int({ min: 10, max: 28 }))}`
    });
  });
  const quotes = opportunities.map((opportunity, i) =>
    record("Quote", `QuoteRef${i + 1}`, {
      Name: `${opportunity.Name} - quote`,
      OpportunityId: `@${opportunity.attributes.referenceId}`,
      ExpirationDate: opportunity.CloseDate
    })
  );
  return { accounts, opportunities, quotes };
}
