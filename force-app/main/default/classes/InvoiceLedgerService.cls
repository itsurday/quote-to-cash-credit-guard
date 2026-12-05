/**
 * Applies stored AR events to the invoice ledger, in the order given (ADR 0002). An event changes an
 * invoice only when its sequence is above the one already applied; otherwise it is kept as STALE.
 * Only events that are still ACCEPTED are read, so a redelivery changes nothing. Every event that is
 * read ends as APPLIED, STALE or FAILED with a reason.
 *
 * One call costs the same number of queries and writes for 1 or 200 events.
 *
 * `with sharing`: it works on the events, invoices and accounts the running user can see. A key
 * whose event the user cannot see is left untouched.
 */
public with sharing class InvoiceLedgerService {
    private static final String APPLIED = 'APPLIED';
    private static final String STALE = 'STALE';
    private static final String FAILED = 'FAILED';
    private static final String OPEN = 'Open';
    private static final String PAST_DUE = 'Past_Due';
    private static final String PAID = 'Paid';
    private static final String ISSUED = 'INVOICE_ISSUED';
    private static final String WENT_PAST_DUE = 'INVOICE_PAST_DUE';
    private static final String HOLD_SET = 'CREDIT_HOLD_SET';
    private static final String HOLD_RELEASED = 'CREDIT_HOLD_RELEASED';

    @TestVisible
    private static Store store = new PlatformStore();

    /** The batch ran into another transaction. The same call can succeed when it is made again. */
    public class TransientException extends Exception {
    }

    // The ledger reads and writes, behind an interface so that tests can make them collide.
    @TestVisible
    private interface Store {
        List<Invoice__c> lockInvoices(Set<String> invoiceNumbers);
        List<Database.UpsertResult> save(List<Invoice__c> invoices);
    }

    @TestVisible
    private with sharing class PlatformStore implements Store {
        public List<Invoice__c> lockInvoices(Set<String> invoiceNumbers) {
            return InvoiceSelector.lockByNumbers(invoiceNumbers);
        }

        // By record ID, not by invoice number: if another transaction created the invoice first,
        // the unique index refuses this row, where an upsert by number would overwrite theirs.
        public List<Database.UpsertResult> save(List<Invoice__c> invoices) {
            return Database.upsert(invoices, false, AccessLevel.USER_MODE);
        }
    }

    /** One stored event, read back, and what became of it. */
    private class Entry {
        private Id recordId;
        private ArEventValidator.Check event;
        private Map<String, Object> payload;
        private Id accountId;
        private String status;
        private String reason;

        private void finish(String newStatus, String newReason) {
            status = newStatus;
            reason = newReason;
        }

        private String invoiceKey() {
            return event.invoiceNumber.toLowerCase();
        }
    }

    /**
     * Applies the events with these keys, in this order. Keys that are repeated, already finished or
     * unknown are ignored.
     * Throws TransientException when another transaction got in the way. The caller must then roll
     * back and try again.
     */
    public static void apply(List<String> eventKeys) {
        List<Entry> entries = readPending(eventKeys);
        if (entries.isEmpty()) {
            return;
        }
        List<Entry> readable = new List<Entry>();
        for (Entry entry : entries) {
            if (entry.status == null) {
                readable.add(entry);
            }
        }
        findCustomers(readable);
        List<Invoice__c> changed = post(readable);
        if (!changed.isEmpty()) {
            save(changed, readable);
            updateCredit(readable);
        }
        record(entries);
    }

    /** Marks the events that are still waiting as FAILED, with the reason. */
    public static void fail(List<String> eventKeys, String reason) {
        List<AR_Event__c> rows = new List<AR_Event__c>();
        for (AR_Event__c pending : ArEventSelector.lockAcceptedByKeys(new Set<String>(eventKeys))) {
            rows.add(
                new AR_Event__c(Id = pending.Id, Status__c = FAILED, Reason__c = reason.left(255))
            );
        }
        if (!rows.isEmpty()) {
            update as user rows;
        }
    }

    private static List<Entry> readPending(List<String> eventKeys) {
        Map<String, AR_Event__c> pending = new Map<String, AR_Event__c>();
        for (AR_Event__c row : ArEventSelector.lockAcceptedByKeys(new Set<String>(eventKeys))) {
            pending.put(row.Event_Key__c, row);
        }
        List<Entry> entries = new List<Entry>();
        for (String key : eventKeys) {
            AR_Event__c row = pending.remove(key);
            if (row != null) {
                entries.add(read(row));
            }
        }
        return entries;
    }

    // Intake stored only valid events, but a stored row can be edited afterwards.
    private static Entry read(AR_Event__c row) {
        Entry entry = new Entry();
        entry.recordId = row.Id;
        String problem;
        try {
            Object item = JSON.deserializeUntyped(row.Payload__c);
            entry.event = ArEventValidator.check(item);
            problem = entry.event.problem;
            if (problem == null) {
                entry.payload = (Map<String, Object>) item;
            }
        } catch (JSONException unreadable) {
            problem = unreadable.getMessage();
        }
        if (problem != null) {
            entry.finish(FAILED, 'UNREADABLE_EVENT: ' + problem);
        }
        return entry;
    }

    private static void findCustomers(List<Entry> entries) {
        Set<String> wanted = new Set<String>();
        for (Entry entry : entries) {
            wanted.add(entry.event.customerId);
        }
        Map<String, Id> found = new Map<String, Id>();
        for (Account customer : AccountSelector.selectByArCustomerIds(wanted)) {
            found.put(customer.AR_Customer_Id__c.toLowerCase(), customer.Id);
        }
        for (Entry entry : entries) {
            entry.accountId = found.get(entry.event.customerId.toLowerCase());
            if (entry.accountId == null) {
                entry.finish(FAILED, 'UNKNOWN_CUSTOMER: no visible account has this customerId');
            }
        }
    }

    // Locks the invoices, then plays the events onto them in order. Returns the invoices to save.
    private static List<Invoice__c> post(List<Entry> entries) {
        Set<String> numbers = new Set<String>();
        for (Entry entry : entries) {
            if (entry.status == null) {
                numbers.add(entry.event.invoiceNumber);
            }
        }
        if (numbers.isEmpty()) {
            return new List<Invoice__c>();
        }
        Map<String, Invoice__c> ledger = new Map<String, Invoice__c>();
        for (Invoice__c invoice : store.lockInvoices(numbers)) {
            ledger.put(invoice.Invoice_Number__c.toLowerCase(), invoice);
        }
        Map<String, Invoice__c> changed = new Map<String, Invoice__c>();
        for (Entry entry : entries) {
            if (entry.status != null) {
                continue;
            }
            Invoice__c invoice = ledger.get(entry.invoiceKey());
            if (invoice == null) {
                invoice = new Invoice__c(
                    Account__c = entry.accountId,
                    Invoice_Number__c = entry.event.invoiceNumber
                );
                ledger.put(entry.invoiceKey(), invoice);
            }
            if (invoice.Account__c != entry.accountId) {
                entry.finish(FAILED, 'CUSTOMER_MISMATCH: the invoice belongs to another customer');
            } else if (
                invoice.Last_Sequence__c != null &&
                entry.event.sequence <= invoice.Last_Sequence__c
            ) {
                entry.finish(
                    STALE,
                    'sequence ' +
                        entry.event.sequence +
                        ' is not above the applied sequence ' +
                        invoice.Last_Sequence__c.longValue()
                );
            } else {
                applyTo(invoice, entry);
                changed.put(entry.invoiceKey(), invoice);
            }
        }
        return changed.values();
    }

    private static void applyTo(Invoice__c invoice, Entry entry) {
        Decimal openBalance = (Decimal) entry.payload.get('openBalance');
        String type = entry.event.eventType;
        invoice.Last_Sequence__c = entry.event.sequence;
        invoice.Open_Balance__c = openBalance;
        if (type == ISSUED) {
            invoice.Amount__c = (Decimal) entry.payload.get('amount');
            invoice.Due_Date__c = Date.valueOf((String) entry.payload.get('dueDate'));
        }
        if (openBalance == 0) {
            invoice.Status__c = PAID;
        } else if (type == WENT_PAST_DUE) {
            invoice.Status__c = PAST_DUE;
        } else if (type == ISSUED || invoice.Status__c != PAST_DUE) {
            // A part payment or a hold leaves a past-due invoice past due.
            invoice.Status__c = OPEN;
        }
    }

    private static void save(List<Invoice__c> invoices, List<Entry> entries) {
        List<Database.UpsertResult> saved = store.save(invoices);
        Map<String, String> refused = new Map<String, String>();
        for (Integer i = 0; i < saved.size(); i++) {
            if (!saved[i].isSuccess()) {
                Database.Error error = saved[i].getErrors()[0];
                String problem = error.getStatusCode() + ': ' + error.getMessage();
                // A Flow that runs inside this write reports its own lock error in the message.
                if (
                    error.getStatusCode() == StatusCode.DUPLICATE_VALUE ||
                    problem.contains(StatusCode.UNABLE_TO_LOCK_ROW.name())
                ) {
                    throw new TransientException(problem);
                }
                refused.put(invoices[i].Invoice_Number__c.toLowerCase(), problem);
            }
        }
        for (Entry entry : entries) {
            if (entry.status != null) {
                continue;
            }
            String problem = refused.get(entry.invoiceKey());
            if (problem == null) {
                entry.finish(APPLIED, null);
            } else {
                entry.finish(FAILED, 'INVOICE_NOT_SAVED: ' + problem);
            }
        }
    }

    // The last hold event in the batch decides the flag of its account.
    private static void updateCredit(List<Entry> entries) {
        Set<Id> accountIds = new Set<Id>();
        Map<Id, Boolean> holds = new Map<Id, Boolean>();
        for (Entry entry : entries) {
            if (entry.status == APPLIED) {
                accountIds.add(entry.accountId);
                String type = entry.event.eventType;
                if (type == HOLD_SET || type == HOLD_RELEASED) {
                    holds.put(entry.accountId, type == HOLD_SET);
                }
            }
        }
        if (accountIds.isEmpty()) {
            return;
        }
        Map<Id, String> failures = CreditPolicyService.recompute(accountIds, holds);
        for (String problem : failures.values()) {
            if (problem.startsWith(StatusCode.UNABLE_TO_LOCK_ROW.name())) {
                throw new TransientException(problem);
            }
        }
        for (Entry entry : entries) {
            if (entry.status == APPLIED && failures.containsKey(entry.accountId)) {
                entry.finish(FAILED, 'CREDIT_NOT_UPDATED: ' + failures.get(entry.accountId));
            }
        }
    }

    private static void record(List<Entry> entries) {
        List<AR_Event__c> rows = new List<AR_Event__c>();
        for (Entry entry : entries) {
            rows.add(
                new AR_Event__c(
                    Id = entry.recordId,
                    Status__c = entry.status,
                    Reason__c = entry.reason?.left(255)
                )
            );
        }
        update as user rows;
    }
}
