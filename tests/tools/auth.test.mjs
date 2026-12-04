import { test, describe } from "node:test";
import assert from "node:assert/strict";
import { createVerify, generateKeyPairSync } from "node:crypto";
import { buildAssertion, requestToken } from "../../tools/replay/auth.mjs";

const { privateKey, publicKey } = generateKeyPairSync("rsa", {
  modulusLength: 2048,
  privateKeyEncoding: { type: "pkcs8", format: "pem" },
  publicKeyEncoding: { type: "spki", format: "pem" }
});
const connection = {
  instanceUrl: "https://x.example.com",
  username: "u@example.com",
  consumerKey: "abc"
};
const decode = (part) => JSON.parse(Buffer.from(part, "base64url"));
const respond = (ok, body) => async () => ({ ok, status: ok ? 200 : 400, json: async () => body });

describe("tools/replay/auth.mjs", () => {
  test("signs a short-lived assertion for the integration user", () => {
    const jwt = buildAssertion({ connection, privateKey, now: 1000 });
    const [header, claims, signature] = jwt.split(".");
    assert.equal(decode(header).alg, "RS256");
    assert.deepEqual(decode(claims), {
      iss: "abc",
      sub: "u@example.com",
      aud: "https://test.salesforce.com",
      exp: 1180
    });
    const valid = createVerify("RSA-SHA256")
      .update(`${header}.${claims}`)
      .verify(publicKey, signature, "base64url");
    assert.ok(valid);
  });

  test("returns the access token", async () => {
    const token = await requestToken({
      connection,
      privateKey,
      fetch: respond(true, { access_token: "t", instance_url: "https://y.example.com" })
    });
    assert.deepEqual(token, { accessToken: "t", instanceUrl: "https://y.example.com" });
  });

  test("reports why a login failed without echoing the assertion", async () => {
    const failing = respond(false, { error: "invalid_grant", error_description: "not approved" });
    await assert.rejects(requestToken({ connection, privateKey, fetch: failing }), (error) => {
      assert.match(error.message, /invalid_grant: not approved/);
      assert.doesNotMatch(error.message, /eyJ/);
      return true;
    });
  });
});
