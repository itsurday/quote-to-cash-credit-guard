import { test, describe } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import {
  connectionDetails,
  injectCertificate,
  injectUsername,
  pausedTrigger
} from "../../scripts/integration-app.mjs";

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

  test("configures the subscriber to run as the integration user, 200 events at a time", () => {
    const template = readFileSync(
      new URL(
        "../../config/event-subscriber/PlatformEventSubscriberConfigs/ArSignalSubscriber.platformEventSubscriberConfig",
        import.meta.url
      ),
      "utf8"
    );
    assert.ok(template.includes("<platformEventConsumer>ArSignalTrigger</platformEventConsumer>"));
    assert.ok(template.includes("<batchSize>200</batchSize>"));
    assert.ok(template.includes("<user>__USERNAME__</user>"));
    const xml = injectUsername(template, { result: { records: [{ Username: "u@example.com" }] } });
    assert.ok(xml.includes("<user>u@example.com</user>"));
  });

  test("refuses to configure a subscriber without an integration user", () => {
    assert.throws(
      () => injectUsername("<user>__USERNAME__</user>", { result: { records: [] } }),
      /integration user/
    );
  });

  test("renders the trigger as inactive, to stop its subscription", () => {
    const meta = "<ApexTrigger><status>Active</status></ApexTrigger>";
    assert.equal(pausedTrigger(meta), "<ApexTrigger><status>Inactive</status></ApexTrigger>");
    assert.throws(() => pausedTrigger("<ApexTrigger/>"), /status/);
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
