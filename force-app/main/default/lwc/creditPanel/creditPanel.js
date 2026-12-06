import { LightningElement, api } from "lwc";
import load from "@salesforce/apex/CreditPanelController.load";

const INVOICE_COLUMNS = [
  { label: "Invoice", fieldName: "invoiceNumber", type: "text" },
  { label: "Due date", fieldName: "dueDate", type: "date-local" },
  {
    label: "Open balance",
    fieldName: "openBalance",
    type: "currency",
    cellAttributes: { alignment: "right" }
  },
  { label: "Status", fieldName: "statusLabel", type: "text" }
];

/** Read-only credit panel for an Account or Quote record page (ADR 0022). */
export default class CreditPanel extends LightningElement {
  invoiceColumns = INVOICE_COLUMNS;
  panel;
  errorMessage;
  isLoading = true;
  _recordId;

  @api
  get recordId() {
    return this._recordId;
  }
  set recordId(value) {
    if (value && value !== this._recordId) {
      this._recordId = value;
      this.fetchPanel();
    }
  }

  fetchPanel() {
    this.isLoading = true;
    this.errorMessage = undefined;
    load({ recordId: this._recordId })
      .then((result) => {
        this.panel = result;
      })
      .catch((error) => {
        this.panel = undefined;
        this.errorMessage = error?.body?.message || error?.message || "The panel could not load.";
      })
      .finally(() => {
        this.isLoading = false;
      });
  }

  get hasData() {
    return !this.isLoading && !this.errorMessage && !!this.panel;
  }

  get statusClass() {
    return `status-${(this.panel.creditStatus || "good").toLowerCase()}`;
  }

  get invoiceRows() {
    return this.panel.invoices.map((invoice) => ({
      ...invoice,
      id: invoice.invoiceNumber,
      statusLabel: (invoice.status || "").replace("_", " ")
    }));
  }

  get hasInvoices() {
    return this.panel.invoices.length > 0;
  }

  get eventRows() {
    return this.panel.events.map((event, index) => ({
      ...event,
      key: `${index}-${event.createdDate}`,
      summary: [event.eventType, event.status, event.reason].filter(Boolean).join(" · ")
    }));
  }

  get hasEvents() {
    return this.panel.events.length > 0;
  }

  get eventsHidden() {
    return !this.panel.eventsVisible;
  }

  get noEventsYet() {
    return this.panel.eventsVisible && !this.hasEvents;
  }
}
