// What a stand-in `sf api request rest` does with a catalogue upsert: it answers one result for each
// record in the body it was given. FAKE_FAILING_OBJECT names an object the "org" refuses.
// Bash, for the body of a case branch in a fake `sf` script.
export const cpqAnswer = `
    for argument in "$@"; do [[ "$argument" == @* ]] && body="\${argument#@}"; done
    node -e '
      const { records } = JSON.parse(require("node:fs").readFileSync(process.argv[1], "utf8"));
      const refused = records[0].attributes.type === process.env.FAKE_FAILING_OBJECT;
      const error = { statusCode: "FIELD_CUSTOM_VALIDATION_EXCEPTION", message: "refused" };
      console.log(JSON.stringify(records.map(() =>
        refused ? { success: false, errors: [error] } : { success: true, created: true })));
    ' "$body"`;
