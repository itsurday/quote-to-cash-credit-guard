import { jest, describe, it, expect, afterEach } from "@jest/globals";
import { createElement } from "lwc";
import CreditPanel from "c/creditPanel";
import load from "@salesforce/apex/CreditPanelController.load";

jest.mock("@salesforce/apex/CreditPanelController.load", () => ({ default: jest.fn() }), {
  virtual: true
});

const HOLD_PANEL = {
  accountId: "001000000000001AAA",
  accountName: "Synthetic Buyer C-100",
  creditStatus: "Hold",
  pastDueAmount: 1500,
  invoices: [
    { invoiceNumber: "INV-1", dueDate: "2026-10-01", openBalance: 1500, status: "Past_Due" },
    { invoiceNumber: "INV-2", dueDate: "2026-12-20", openBalance: 200, status: "Open" }
  ],
  eventsVisible: true,
  events: [
    {
      eventType: "INVOICE_ISSUED",
      status: "APPLIED",
      reason: null,
      createdDate: "2026-12-01T10:00:00.000Z"
    },
    {
      eventType: "PAYMENT_RECEIVED",
      status: "REJECTED",
      reason: "Unknown invoice",
      createdDate: "2026-12-02T10:00:00.000Z"
    }
  ]
};

const flushPromises = () => new Promise((resolve) => setTimeout(resolve, 0));

function mount(recordId = "001000000000001AAA") {
  const element = createElement("c-credit-panel", { is: CreditPanel });
  element.recordId = recordId;
  document.body.appendChild(element);
  return element;
}

describe("c-credit-panel", () => {
  afterEach(() => {
    while (document.body.firstChild) {
      document.body.removeChild(document.body.firstChild);
    }
    jest.clearAllMocks();
  });

  it("shows the status, the past-due amount, the invoices and the events", async () => {
    load.mockResolvedValue(HOLD_PANEL);
    const element = mount();
    await flushPromises();

    expect(load).toHaveBeenCalledWith({ recordId: "001000000000001AAA" });
    const badge = element.shadowRoot.querySelector("lightning-badge");
    expect(badge.label).toBe("Hold");
    expect(badge.classList.contains("status-hold")).toBe(true);
    expect(element.shadowRoot.querySelector("lightning-formatted-number").value).toBe(1500);
    const table = element.shadowRoot.querySelector("lightning-datatable");
    expect(table.data).toHaveLength(2);
    expect(table.data[0].invoiceNumber).toBe("INV-1");
    const events = element.shadowRoot.querySelectorAll("[data-id='event']");
    expect(events).toHaveLength(2);
    expect(events[1].textContent).toContain("Unknown invoice");
    expect(element.shadowRoot.querySelector("lightning-button")).toBeNull();
  });

  it("shows empty texts when there are no invoices and no events", async () => {
    load.mockResolvedValue({
      ...HOLD_PANEL,
      creditStatus: "Good",
      pastDueAmount: 0,
      invoices: [],
      events: []
    });
    const element = mount();
    await flushPromises();

    expect(element.shadowRoot.querySelector("lightning-badge").label).toBe("Good");
    expect(element.shadowRoot.querySelector("lightning-datatable")).toBeNull();
    expect(element.shadowRoot.querySelector("[data-id='no-invoices']").textContent).toBe(
      "No open invoices."
    );
    expect(element.shadowRoot.querySelector("[data-id='no-events']").textContent).toBe(
      "No AR events yet."
    );
  });

  it("says why the events are missing when the user may not read them", async () => {
    load.mockResolvedValue({ ...HOLD_PANEL, eventsVisible: false, events: [] });
    const element = mount();
    await flushPromises();

    expect(element.shadowRoot.querySelector("[data-id='events-hidden']")).not.toBeNull();
    expect(element.shadowRoot.querySelector("[data-id='no-events']")).toBeNull();
  });

  it("shows the error message and no data when the call fails", async () => {
    load.mockRejectedValue({ body: { message: "The account is not available to you." } });
    const element = mount();
    await flushPromises();

    const alert = element.shadowRoot.querySelector("[role='alert']");
    expect(alert.textContent).toContain("The account is not available to you.");
    expect(element.shadowRoot.querySelector("lightning-badge")).toBeNull();
  });

  it("shows a spinner while the call is pending", async () => {
    load.mockReturnValue(new Promise(() => {}));
    const element = mount();
    await flushPromises();

    expect(element.shadowRoot.querySelector("lightning-spinner")).not.toBeNull();
  });
});
