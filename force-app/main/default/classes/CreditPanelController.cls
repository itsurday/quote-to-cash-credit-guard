/**
 * Read-only data for the `creditPanel` component on the Account and Quote pages (ADR 0022).
 * `with sharing`: the panel runs as the person who opens the page, so it shows only accounts that
 * person may see. Every query is in a selector, `WITH USER_MODE`. There is no `as system` access.
 */
public with sharing class CreditPanelController {
    private static final Integer MAX_ROWS = 10;

    /** An open invoice. */
    public class InvoiceRow {
        @AuraEnabled
        public String invoiceNumber;
        @AuraEnabled
        public Date dueDate;
        @AuraEnabled
        public Decimal openBalance;
        @AuraEnabled
        public String status;
    }

    /** An AR event. */
    public class EventRow {
        @AuraEnabled
        public String eventType;
        @AuraEnabled
        public String status;
        @AuraEnabled
        public String reason;
        @AuraEnabled
        public Datetime createdDate;
    }

    /** Everything the panel shows. */
    public class Panel {
        @AuraEnabled
        public Id accountId;
        @AuraEnabled
        public String accountName;
        @AuraEnabled
        public String creditStatus;
        @AuraEnabled
        public Decimal pastDueAmount;
        @AuraEnabled
        public List<InvoiceRow> invoices = new List<InvoiceRow>();
        /** False when the user may not read AR events: the list is then empty by design. */
        @AuraEnabled
        public Boolean eventsVisible = false;
        @AuraEnabled
        public List<EventRow> events = new List<EventRow>();
    }

    /**
     * The panel for an Account or a Quote. A quote is resolved to its account.
     * @param recordId the Id of an Account or a Quote
     * @throws AuraHandledException when the Id is of another type or the account is not visible
     */
    @AuraEnabled(cacheable=true)
    public static Panel load(Id recordId) {
        Id accountId = resolveAccountId(recordId);
        List<Account> found = AccountSelector.selectCreditById(accountId);
        if (found.isEmpty()) {
            throw fail('The account is not available to you.');
        }
        Account account = found[0];

        Panel panel = new Panel();
        panel.accountId = account.Id;
        panel.accountName = account.Name;
        panel.creditStatus = account.Credit_Status__c;
        panel.pastDueAmount = account.Past_Due_Amount__c;
        for (Invoice__c invoice : InvoiceSelector.openByAccount(account.Id, MAX_ROWS)) {
            InvoiceRow row = new InvoiceRow();
            row.invoiceNumber = invoice.Invoice_Number__c;
            row.dueDate = invoice.Due_Date__c;
            row.openBalance = invoice.Open_Balance__c;
            row.status = invoice.Status__c;
            panel.invoices.add(row);
        }
        // AR events are raw integration data (docs/security.md): most roles may not read them.
        panel.eventsVisible = Schema.sObjectType.AR_Event__c.isAccessible();
        if (panel.eventsVisible && account.AR_Customer_Id__c != null) {
            for (
                AR_Event__c event : ArEventSelector.latestByCustomer(
                    account.AR_Customer_Id__c,
                    MAX_ROWS
                )
            ) {
                EventRow row = new EventRow();
                row.eventType = event.Type__c;
                row.status = event.Status__c;
                row.reason = event.Reason__c;
                row.createdDate = event.CreatedDate;
                panel.events.add(row);
            }
        }
        return panel;
    }

    private static Id resolveAccountId(Id recordId) {
        if (recordId != null) {
            if (recordId.getSObjectType() == Account.SObjectType) {
                return recordId;
            }
            if (recordId.getSObjectType() == Quote.SObjectType) {
                List<Quote> quotes = QuoteSelector.selectAccountById(recordId);
                if (quotes.isEmpty() || quotes[0].AccountId == null) {
                    throw fail('The quote has no account available to you.');
                }
                return quotes[0].AccountId;
            }
        }
        throw fail('The credit panel works on an Account or Quote record.');
    }

    private static AuraHandledException fail(String message) {
        AuraHandledException error = new AuraHandledException(message);
        error.setMessage(message);
        return error;
    }
}
