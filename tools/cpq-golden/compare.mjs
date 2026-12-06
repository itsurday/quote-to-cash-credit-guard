// Compare a golden quote to a priced result. No external deps.

/** Round money to cents for comparison. */
const cents = (money) => Math.round(money * 100);

/** Format money with two decimal places. */
const formatMoney = (value) => {
  const normalized = value ?? 0;
  return String(normalized.toFixed(2));
};

export function compareQuote(expected, priced) {
  const expectedLinesByProduct = new Map(expected.lines.map((line) => [line.product, line]));

  const pricedLinesByProduct = new Map(priced.lines.map((line) => [line.product, line]));

  const differences = [];

  // First: for each expected line in order
  for (const line of expected.lines) {
    const pricedLine = pricedLinesByProduct.get(line.product);

    if (!pricedLine) {
      differences.push(
        `Line ${line.product}: expected ${formatMoney(line.expectedNetTotal)}, not priced`
      );
    } else if (cents(line.expectedNetTotal) !== cents(pricedLine.netTotal)) {
      differences.push(
        `Line ${line.product}: expected ${formatMoney(
          line.expectedNetTotal
        )}, got ${formatMoney(pricedLine.netTotal)}`
      );
    }
  }

  // Then: for each priced line whose product is not in expected.lines
  for (const line of priced.lines) {
    if (!expectedLinesByProduct.has(line.product)) {
      differences.push(`Line ${line.product}: not expected, got ${formatMoney(line.netTotal)}`);
    }
  }

  // Last: if the quote net amounts differ
  if (cents(expected.expectedNetAmount) !== cents(priced.netAmount)) {
    differences.push(
      `Quote net amount: expected ${formatMoney(expected.expectedNetAmount)}, got ${formatMoney(
        priced.netAmount
      )}`
    );
  }

  return {
    name: expected.name,
    expectedNetAmount: expected.expectedNetAmount,
    actualNetAmount: priced.netAmount,
    passed: differences.length === 0,
    differences
  };
}
