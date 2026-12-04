import { test, describe } from "node:test";
import assert from "node:assert/strict";
import { connectionDetails, injectCertificate } from "../../scripts/integration-app.mjs";

const PEM = "-----BEGIN CERTIFICATE-----\nQUJD\nREVG\n-----END CERTIFICATE-----\n";

describe("scripts/integration-app.mjs", () => {
  test("puts the certificate body, without PEM lines, into the template", () => {
    const xml = injectCertificate("<certificate>__CERTIFICATE__</certificate>", PEM);
    assert.equal(xml, "<certificate>QUJDREVG</certificate>");
  });

  test("refuses a file that holds a private key", () => {
    const key = PEM.replaceAll("CERTIFICATE", "PRIVATE KEY");
    assert.throws(() => injectCertificate("__CERTIFICATE__", key), /not a certificate/);
  });

  test("reads the consumer key, username and instance URL, and nothing else", () => {
    const details = connectionDetails({
      globalOauthXml: "<consumerKey>abc.123</consumerKey>",
      userQuery: { result: { records: [{ Username: "u@example.com" }] } },
      orgDisplay: { result: { instanceUrl: "https://x.example.com", accessToken: "secret" } }
    });
    assert.deepEqual(details, {
      instanceUrl: "https://x.example.com",
      username: "u@example.com",
      consumerKey: "abc.123"
    });
  });

  test("fails loudly when the integration user is missing", () => {
    assert.throws(
      () =>
        connectionDetails({
          globalOauthXml: "<consumerKey>abc</consumerKey>",
          userQuery: { result: { records: [] } },
          orgDisplay: { result: { instanceUrl: "https://x.example.com" } }
        }),
      /integration user/
    );
  });
});
