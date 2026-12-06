import { jest, describe, it, expect, afterEach } from "@jest/globals";
import { createElement } from "lwc";
import CollectionsHowToArticles from "c/collectionsHowToArticles";
import articles from "@salesforce/apex/CollectionsHowToController.articles";

jest.mock("@salesforce/apex/CollectionsHowToController.articles", () => ({ default: jest.fn() }), {
  virtual: true
});

const ARTICLES = [
  { id: "ka0000000000001AAA", title: "Offer a payment plan", summary: "Plan summary" },
  { id: "ka0000000000002AAA", title: "Handle an invoice dispute", summary: "Dispute summary" },
  { id: "ka0000000000003AAA", title: "Release a credit hold", summary: "Hold summary" }
];

const flushPromises = () => new Promise((resolve) => setTimeout(resolve, 0));

function mount() {
  const element = createElement("c-collections-how-to-articles", { is: CollectionsHowToArticles });
  document.body.appendChild(element);
  return element;
}

describe("c-collections-how-to-articles", () => {
  afterEach(() => {
    while (document.body.firstChild) {
      document.body.removeChild(document.body.firstChild);
    }
    jest.clearAllMocks();
  });

  it("lists every article with a link to it", async () => {
    articles.mockResolvedValue(ARTICLES);
    const element = mount();
    await flushPromises();

    const links = element.shadowRoot.querySelectorAll("a[data-id='article-link']");
    expect(links).toHaveLength(3);
    expect(links[0].textContent).toBe("Offer a payment plan");
    expect(links[0].getAttribute("href")).toBe(
      "/lightning/r/Knowledge__kav/ka0000000000001AAA/view"
    );
    expect(element.shadowRoot.querySelector("[data-id='empty']")).toBeNull();
  });

  it("shows an empty state when there are no articles", async () => {
    articles.mockResolvedValue([]);
    const element = mount();
    await flushPromises();

    expect(element.shadowRoot.querySelectorAll("a[data-id='article-link']")).toHaveLength(0);
    expect(element.shadowRoot.querySelector("[data-id='empty']")).not.toBeNull();
  });

  it("shows the error message when the load fails", async () => {
    articles.mockRejectedValue({ body: { message: "No access" } });
    const element = mount();
    await flushPromises();

    expect(element.shadowRoot.querySelector("[role='alert']").textContent).toBe("No access");
  });
});
