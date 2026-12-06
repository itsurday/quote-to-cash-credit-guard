// The table the check prints: one row per quote, then the differences of every failed quote.
const money = (amount) => amount.toFixed(2);

export function formatTable(results) {
  const width = Math.max(5, ...results.map((result) => result.name.length));
  const row = (name, expected, actual, verdict) =>
    `${name.padEnd(width)}  ${expected.padStart(10)}  ${actual.padStart(10)}  ${verdict}`;
  const rows = results.map((result) =>
    row(
      result.name,
      money(result.expectedNetAmount),
      money(result.actualNetAmount),
      result.passed ? "PASS" : "FAIL"
    )
  );
  const problems = results.flatMap((result) =>
    result.differences.map((difference) => `${result.name}: ${difference}`)
  );
  return [
    row("Quote", "Expected", "Actual", "Result"),
    ...rows,
    ...(problems.length ? ["", ...problems] : [])
  ].join("\n");
}
