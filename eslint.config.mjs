import js from "@eslint/js";
import globals from "globals";
import { createRequire } from "node:module";

// The Salesforce LWC config ships as CommonJS (ADR 0022).
const lwcConfig = createRequire(import.meta.url)("@salesforce/eslint-config-lwc");

export default [
  { ignores: ["node_modules/**", "coverage/**", "test-results/**"] },
  js.configs.recommended,
  ...lwcConfig.configs.recommended.map((config) => ({
    ...config,
    files: ["force-app/**/lwc/**/*.js"]
  })),
  {
    files: ["force-app/**/lwc/**/__tests__/*.js"],
    languageOptions: { globals: globals.jest },
    // Tests wait for a mocked promise chain with a timer.
    rules: { "@lwc/lwc/no-async-operation": "off" }
  },
  {
    files: ["**/*.mjs", "**/*.cjs"],
    languageOptions: { ecmaVersion: "latest", sourceType: "module", globals: globals.node }
  }
];
