// The few REST calls the replay needs, made as the integration user.
const API = "/services/data/v68.0";
const INTAKE = "/services/apexrest/ar/v1/events";
const OUTBOX = "/services/apexrest/ar/v1/outbox";
const POST_ATTEMPTS = 3;
const RETRY_PAUSE_MS = 2_000;
// Nothing else may go into a query: these are the characters the event contract allows.
const IDENTIFIER = /^[A-Za-z0-9][A-Za-z0-9._:-]*$/;
const SOSL_RESERVED = /[?&|!{}[\]()^~*:\\"'+-]/g;

/** The values as a quoted SOQL list. Anything that is not a contract identifier is refused. */
export function soqlList(values) {
  return values
    .map((value) => {
      if (typeof value !== "string" || !IDENTIFIER.test(value)) {
        throw new Error(`Cannot query for ${JSON.stringify(value)}: not an identifier`);
      }
      return `'${value}'`;
    })
    .join(",");
}

/** A search term with every SOSL reserved character escaped, so it is only ever text. */
export function soslTerm(text) {
  const term = text.trim();
  if (term.length < 2) throw new Error("A search needs at least two characters");
  return term.replace(SOSL_RESERVED, "\\$&");
}

const pauseFor = (milliseconds) => new Promise((resolve) => setTimeout(resolve, milliseconds));

export function createClient({ token, fetch = globalThis.fetch, pause = pauseFor }) {
  const send = (path, options = {}) =>
    fetch(`${token.instanceUrl}${path}`, {
      ...options,
      headers: {
        Authorization: `Bearer ${token.accessToken}`,
        "Content-Type": "application/json"
      }
    });

  async function read(response, what) {
    if (!response.ok) {
      throw new Error(`${what} failed with ${response.status}: ${await response.text()}`);
    }
    return response.json();
  }

  const get = async (path, what) => read(await send(path), what);

  return {
    /**
     * Posts one batch and returns one result per event. A 503 means nothing was stored, so the
     * same batch is sent again.
     */
    async postEvents(events) {
      const body = JSON.stringify({ events });
      for (let attempt = 1; ; attempt++) {
        const response = await send(INTAKE, { method: "POST", body });
        if (response.status !== 503 || attempt === POST_ATTEMPTS) {
          return (await read(response, "Posting events")).results;
        }
        await pause(RETRY_PAUSE_MS);
      }
    },

    /** The outbox messages that are due. */
    async pullOutbox(limit = 50) {
      return (await get(`${OUTBOX}?limit=${limit}`, "Reading the outbox")).messages;
    },

    /** Reports one result per message: [{messageKey, result: "SENT" | "FAILED", error}]. */
    async acknowledge(items) {
      const response = await send(`${OUTBOX}/ack`, { method: "POST", body: JSON.stringify(items) });
      return (await read(response, "Acknowledging messages")).results;
    },

    async query(soql) {
      let page = await get(`${API}/query?${new URLSearchParams({ q: soql })}`, "Query");
      const records = [...page.records];
      while (!page.done) {
        page = await get(page.nextRecordsUrl, "Query");
        records.push(...page.records);
      }
      return records;
    },

    /** AR customers whose customer ID, name or other text matches, found with SOSL. */
    async findAccounts(text) {
      const sosl =
        `FIND {${soslTerm(text)}} IN ALL FIELDS RETURNING Account(` +
        "AR_Customer_Id__c, Name, Credit_Status__c, Past_Due_Amount__c " +
        "WHERE AR_Customer_Id__c != null ORDER BY AR_Customer_Id__c LIMIT 10)";
      const found = await get(`${API}/search?${new URLSearchParams({ q: sosl })}`, "Search");
      return found.searchRecords;
    }
  };
}
