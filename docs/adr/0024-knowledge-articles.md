# ADR 0024: Knowledge articles for collections agents

- Status: Accepted
- Date: 2026-12-06

## Context

A collections agent should find three short how-to articles (payment plan, dispute, credit hold
release) from the case. Salesforce Knowledge must be on in the org, and it cannot be switched off again.

## Decision

- **Lightning Knowledge on.** `config/project-scratch-def.json` has the `Knowledge` feature and
  `knowledgeSettings` (`enableKnowledge`, `enableLightningKnowledge`). The org that already existed was
  changed by deploying a `KnowledgeSettings` file; that works in a Developer Edition scratch org. A fresh
  org from the definition file was not created in this change (one org per project), so that path is not
  yet proved.
- **One record type**, `Knowledge__kav.Collections_How_To`, and one long text field `Steps__c` for the
  article text. An HTML field named `Body__c` was tried first; the deploy said "unchanged" and no field
  existed, so a long text area was used.
- **Articles from a script.** `scripts/apex/knowledge-articles.apex` inserts and publishes the three
  articles. It finds them by URL name, so `setup.sh` can run again. `scripts/apex/knowledge-user.apex`
  gives the setup user the Knowledge User licence.
- **Case record page** `Collections_Case_Record_Page` has the standard Knowledge component
  (`forceKnowledge:articleSearchDesktop`) and is the Case view page for all Case records.
- **Access.** `Collections_Agent` reads `Knowledge__kav`, the record type and `Steps__c`. A person also
  needs the Knowledge User checkbox on the user (not a permission set setting).
- No data categories: three articles do not need a tree.

## Consequences

- The standard component is a search box. In a Lightning console it did **not** suggest the three articles
  from the case subject, and it has no property for a search term.
- Each agent user needs the Knowledge User checkbox set by an admin.

## Build versus configure: the how-to list

- **Why not configure.** The standard component only searches. A console Knowledge utility would suggest
  articles, but four guessed component names were refused, so that path is not proved.
- **Smallest fix.** LWC `collectionsHowToArticles` on the Case page lists up to five Online, latest-version
  `Collections_How_To` articles with a link to each, and an empty state. Apex: `CollectionsHowToController.articles()`
  (`with sharing`) calls `KnowledgeSelector.selectOnlineHowTo` (`WITH USER_MODE`). The standard search stays beside it.
- **Access.** `Collections_Agent` gets the controller class. Tests: `CollectionsHowToControllerTest` (published
  listed, draft not, empty, cap of five, run as a Collections_Agent user) and the Jest test of the component.
- **Not done.** Matching articles to the case subject, Einstein recommendations, article authoring.
