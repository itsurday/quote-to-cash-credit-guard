import { LightningElement } from "lwc";
import articles from "@salesforce/apex/CollectionsHowToController.articles";

/** Lists the published how-to articles on the Collections case page (ADR 0024). */
export default class CollectionsHowToArticles extends LightningElement {
  rows;
  errorMessage;

  connectedCallback() {
    articles()
      .then((data) => {
        this.rows = data.map((article) => ({
          ...article,
          href: `/lightning/r/Knowledge__kav/${article.id}/view`
        }));
      })
      .catch((error) => {
        this.errorMessage =
          error?.body?.message || error?.message || "The articles could not load.";
      });
  }

  get hasArticles() {
    return !!this.rows && this.rows.length > 0;
  }

  get isEmpty() {
    return !!this.rows && this.rows.length === 0;
  }
}
