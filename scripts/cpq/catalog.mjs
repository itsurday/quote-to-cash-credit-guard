// Turns the catalogue files in data/cpq into upsert requests for the REST sObject Collections
// resource, and reads the answers (ADR 0018). scripts/cpq/load-catalog.sh makes the requests.
//
//   node scripts/cpq/catalog.mjs steps  <folder>
//   node scripts/cpq/catalog.mjs query  <folder> <object>
//   node scripts/cpq/catalog.mjs body   <folder> <object> <existing.json> <price book id> <out.json>
//   node scripts/cpq/catalog.mjs report <folder> <object> <answer.json>
import { readFileSync, writeFileSync } from "node:fs";
import { join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const KEY = "QTC_Key__c";
const STANDARD_PRICEBOOK = "@standard";
// The most records one sObject Collections request takes.
const LIMIT = 200;

const readJson = (path) => JSON.parse(readFileSync(path, "utf8"));

/** The steps of plan.json, in load order, each with the records of its file. */
export function loadPlan(folder) {
  return readJson(join(folder, "plan.json")).map((step) => ({
    ...step,
    records: readJson(join(folder, step.file)).records
  }));
}

/** The query for the keys of this step that the org already has. */
export function existingKeysQuery({ sobject, records }) {
  const keys = records.map((record) => {
    const key = record[KEY];
    // The key goes into the query text, so only characters that cannot end the string.
    if (!/^[a-z0-9-]+$/.test(key ?? "")) throw new Error(`Not a valid key in ${sobject}: ${key}`);
    return `'${key}'`;
  });
  return `SELECT ${KEY} FROM ${sobject} WHERE ${KEY} IN (${keys.join(",")})`;
}

/**
 * The request body that upserts one step. Records the org already has lose their create-only
 * fields, because the platform refuses an update that names them.
 */
export function upsertBody(
  { sobject, records, insertOnly = [] },
  { existingKeys, standardPricebookId }
) {
  if (records.length > LIMIT) {
    throw new Error(`${sobject} has ${records.length} records; one request takes ${LIMIT}`);
  }
  const existing = new Set(existingKeys);
  return {
    allOrNone: true,
    records: records.map((record) => {
      const fields = Object.entries(record)
        .filter(([name]) => !(existing.has(record[KEY]) && insertOnly.includes(name)))
        .map(([name, value]) => [name, value === STANDARD_PRICEBOOK ? standardPricebookId : value]);
      return { attributes: { type: sobject }, ...Object.fromEntries(fields) };
    })
  };
}

const reason = (error) => [error.statusCode, error.message].filter(Boolean).join(" ");

/** One line saying what an answer did. Throws with the org's reasons when any record failed. */
export function summarise({ sobject, records }, answer) {
  if (!Array.isArray(answer) || answer.length !== records.length || !("success" in answer[0])) {
    throw new Error(`${sobject}: unexpected answer ${JSON.stringify(answer)}`);
  }
  const failures = answer.flatMap((result, index) =>
    result.success
      ? []
      : result.errors
          // In an all-or-none request, the records that did nothing wrong say only this.
          .filter((error) => error.statusCode !== "ALL_OR_NONE_OPERATION_ROLLED_BACK")
          .map((error) => `${records[index][KEY]}: ${reason(error)}`)
  );
  if (answer.some((result) => !result.success)) {
    throw new Error(`${sobject} was not loaded.\n${failures.join("\n")}`);
  }
  const created = answer.filter((result) => result.created).length;
  return `${sobject}: ${created} created, ${answer.length - created} updated`;
}

function main([command, folder, sobject, ...rest]) {
  const steps = loadPlan(folder);
  if (command === "steps") {
    console.log(steps.map((step) => step.sobject).join("\n"));
    return;
  }
  const step = steps.find((candidate) => candidate.sobject === sobject);
  if (!step) throw new Error(`The plan has no step for ${sobject}`);
  if (command === "query") {
    console.log(existingKeysQuery(step));
  } else if (command === "body") {
    const [existingFile, standardPricebookId, out] = rest;
    const existingKeys = readJson(existingFile).result.records.map((record) => record[KEY]);
    writeFileSync(out, JSON.stringify(upsertBody(step, { existingKeys, standardPricebookId })));
  } else if (command === "report") {
    console.log(summarise(step, readJson(rest[0])));
  } else {
    throw new Error(`Unknown command: ${command}`);
  }
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  try {
    main(process.argv.slice(2));
  } catch (error) {
    console.error(error.message);
    process.exit(1);
  }
}
