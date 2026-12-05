// The two JSON steps of scripts/cpq/price-check.sh:
//   request <quote model> <body file>   wraps the quote that was read into a calculator request
//   verify <calculated model>           fails unless CPQ priced the synthetic quote as expected
import { readFileSync, writeFileSync } from "node:fs";
import { readPrices } from "./quote-result.mjs";

// scripts/apex/cpq-quote.apex: 3 units of a product whose list price is 100, with no discount.
const EXPECTED_NET_AMOUNT = 300;

function readModel(path) {
  const text = readFileSync(path, "utf8");
  const model = JSON.parse(text);
  // An Apex REST error is an array of messages, with an exit code of 0.
  if (!model?.record) throw new Error(`CPQ did not return a quote: ${text.slice(0, 1000)}`);
  return model;
}

function verify(path) {
  const { netAmount, lines } = readPrices(readModel(path));
  if (netAmount !== EXPECTED_NET_AMOUNT) {
    throw new Error(`Expected a net amount of ${EXPECTED_NET_AMOUNT}, CPQ returned ${netAmount}`);
  }
  const detail = lines.map(
    (line) => `quantity ${line.quantity}, list price ${line.listPrice}, net price ${line.netPrice}`
  );
  console.log(`CPQ calculated the quote. Net amount ${netAmount} (${detail.join("; ")})`);
}

const [command, input, output] = process.argv.slice(2);
try {
  if (command === "request") {
    const context = JSON.stringify({ quote: readModel(input) });
    writeFileSync(output, JSON.stringify({ context }));
  } else if (command === "verify") {
    verify(input);
  } else {
    throw new Error("Usage: price-check.mjs request <quote> <body> | verify <calculated>");
  }
} catch (error) {
  console.error(error.message);
  process.exit(1);
}
