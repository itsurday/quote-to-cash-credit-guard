import { test, describe } from "node:test";
import assert from "node:assert/strict";
import { createClient, soqlList, soslTerm } from "../../tools/replay/salesforce.mjs";

const token = { instanceUrl: "https://x.example.com", accessToken: "SECRET-TOKEN" };
const answer = (status, body) => ({
  ok: status < 300,
  status,
  json: async () => body,
  text: async () => JSON.stringify(body)
});

function client(...answers) {
  const calls = [];
  const pauses = [];
  const fetch = async (url, options) => {
    calls.push({ url, options });
    return answers[Math.min(calls.length, answers.length) - 1];
  };
  const pause = async (milliseconds) => pauses.push(milliseconds);
  return { api: createClient({ token, fetch, pause }), calls, pauses };
}

describe("tools/replay/salesforce.mjs", () => {
  test("posts a batch to the versioned endpoint with the token", async () => {
    const { api, calls } = client(answer(200, { results: [{ index: 0, status: "ACCEPTED" }] }));
    const results = await api.postEvents([{ eventId: "e1" }]);
    assert.deepEqual(results, [{ index: 0, status: "ACCEPTED" }]);
    assert.equal(calls[0].url, "https://x.example.com/services/apexrest/ar/v1/events");
    assert.equal(calls[0].options.method, "POST");
    assert.equal(calls[0].options.headers.Authorization, "Bearer SECRET-TOKEN");
    assert.deepEqual(JSON.parse(calls[0].options.body), { events: [{ eventId: "e1" }] });
  });

  // The contract: 503 means nothing was stored, so the same batch is sent again.
  test("sends the same batch again after a 503", async () => {
    const { api, calls, pauses } = client(answer(503, {}), answer(200, { results: [] }));
    await api.postEvents([{ eventId: "e1" }]);
    assert.equal(calls.length, 2);
    assert.equal(calls[1].options.body, calls[0].options.body);
    assert.equal(pauses.length, 1);
  });

  test("gives up after three 503 answers", async () => {
    const { api, calls } = client(answer(503, { error: "STORAGE_FAILED" }));
    await assert.rejects(api.postEvents([{}]), /503.*STORAGE_FAILED/);
    assert.equal(calls.length, 3);
  });

  test("does not retry a refused request, and never shows the token", async () => {
    const { api, calls } = client(answer(400, { error: "INVALID_BATCH" }));
    await assert.rejects(api.postEvents([]), (error) => {
      assert.match(error.message, /400.*INVALID_BATCH/);
      assert.doesNotMatch(error.message, /SECRET-TOKEN/);
      return true;
    });
    assert.equal(calls.length, 1);
  });

  test("reads every page of a query", async () => {
    const { api, calls } = client(
      answer(200, { done: false, records: [1], nextRecordsUrl: "/services/data/v68.0/query/x-1" }),
      answer(200, { done: true, records: [2] })
    );
    assert.deepEqual(await api.query("SELECT Id FROM Account"), [1, 2]);
    assert.match(calls[0].url, /\/services\/data\/v68\.0\/query\?q=SELECT\+Id\+FROM\+Account$/);
    assert.equal(calls[1].url, "https://x.example.com/services/data/v68.0/query/x-1");
  });

  test("quotes identifiers for SOQL and refuses anything else", () => {
    assert.equal(soqlList(["AR-1", "demo.2:a_b"]), "'AR-1','demo.2:a_b'");
    assert.throws(() => soqlList(["x') OR Name != ('"]), /not an identifier/);
    assert.throws(() => soqlList([undefined]), /not an identifier/);
  });

  test("escapes every SOSL reserved character", () => {
    assert.equal(soslTerm("AR-D001"), "AR\\-D001");
    assert.equal(soslTerm('a} IN ALL FIELDS "*'), 'a\\} IN ALL FIELDS \\"\\*');
    assert.equal(soslTerm("a\\b"), "a\\\\b");
  });

  test("needs two characters to search", () => {
    assert.throws(() => soslTerm(" a "), /two characters/);
  });

  test("searches accounts by customer ID or name", async () => {
    const { api, calls } = client(answer(200, { searchRecords: [{ Name: "Sample" }] }));
    assert.deepEqual(await api.findAccounts("AR-D001"), [{ Name: "Sample" }]);
    const sosl = new URL(calls[0].url).searchParams.get("q");
    assert.match(sosl, /^FIND \{AR\\-D001\} IN ALL FIELDS RETURNING Account\(/);
    assert.match(sosl, /WHERE AR_Customer_Id__c != null/);
  });
});
