// OAuth 2.0 JWT bearer login as the integration user. No dependency: Node signs the assertion.
import { createSign } from "node:crypto";
import { readFileSync } from "node:fs";

// Scratch orgs and sandboxes use the test audience.
const AUDIENCE = "https://test.salesforce.com";
const LIFETIME_SECONDS = 180;

const encode = (value) => Buffer.from(JSON.stringify(value)).toString("base64url");

export function readConnection(secretsDirectory = ".secrets") {
  return {
    connection: JSON.parse(
      readFileSync(`${secretsDirectory}/ar-integration.connection.json`, "utf8")
    ),
    privateKey: readFileSync(`${secretsDirectory}/ar-integration.key`, "utf8")
  };
}

export function buildAssertion({ connection, privateKey, now = Math.floor(Date.now() / 1000) }) {
  const body = [
    encode({ alg: "RS256" }),
    encode({
      iss: connection.consumerKey,
      sub: connection.username,
      aud: AUDIENCE,
      exp: now + LIFETIME_SECONDS
    })
  ].join(".");
  const signature = createSign("RSA-SHA256").update(body).sign(privateKey, "base64url");
  return `${body}.${signature}`;
}

export async function requestToken({ connection, privateKey, fetch = globalThis.fetch }) {
  const response = await fetch(`${connection.instanceUrl}/services/oauth2/token`, {
    method: "POST",
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion: buildAssertion({ connection, privateKey })
    })
  });
  const body = await response.json().catch(() => {
    throw new Error(
      `Login failed (${response.status}): ${connection.instanceUrl} did not answer with JSON. ` +
        "If the org was replaced, run scripts/setup.sh again."
    );
  });
  if (!response.ok) {
    throw new Error(
      `Login failed (${response.status}) ${body.error}: ${body.error_description ?? ""}`
    );
  }
  return { accessToken: body.access_token, instanceUrl: body.instance_url };
}
