/**
 * Takes a batch of AR events: validates each one, stores it under its unique key and signals the
 * subscriber for new rows only (ADR 0002, ADR 0012). Every item gets a result, and every item that is
 * not a repeat leaves a row, rejected ones included.
 *
 * `with sharing`: the caller may only post events for customers it can see. A customer that is not
 * shared with the integration user is therefore answered as unknown.
 */
public with sharing class ArEventIntakeService {
    public static final Integer MAX_EVENTS = 200;
    private static final String ACCEPTED = 'ACCEPTED';
    private static final String DUPLICATE = 'DUPLICATE';
    private static final String REJECTED = 'REJECTED';
    private static final String INVALID_PAYLOAD = 'INVALID_PAYLOAD';
    private static final String UNKNOWN_CUSTOMER = 'UNKNOWN_CUSTOMER';
    // An event ID cannot contain '#', so a rejected row can never take the key of a real event.
    private static final String REJECTED_KEY_PREFIX = '#REJECTED#';

    @TestVisible
    private static Gateway gateway = new PlatformGateway();

    /** The answer for one item of the batch. */
    public class EventResult {
        /** Position of the item in the batch, from 0. */
        public Integer index;
        public String eventId;
        public String status;
        public String reason;
        public String detail;
    }

    /** The batch could not be kept. Nothing was stored, so the sender must send it again. */
    public class StorageException extends Exception {
    }

    // The two writes, behind an interface so that tests can fail them and watch them.
    @TestVisible
    private interface Gateway {
        List<Database.SaveResult> store(List<AR_Event__c> rows);
        List<Database.SaveResult> publish(List<AR_Signal__e> signals);
    }

    @TestVisible
    private with sharing class PlatformGateway implements Gateway {
        // Insert, not upsert: an upsert would overwrite the stored event with the resent one. The
        // unique index refuses the second row just as atomically (ADR 0012).
        public List<Database.SaveResult> store(List<AR_Event__c> rows) {
            return Database.insert(rows, false, AccessLevel.USER_MODE);
        }

        public List<Database.SaveResult> publish(List<AR_Signal__e> signals) {
            return EventBus.publish(signals);
        }
    }

    /**
     * Processes the items of one request, as returned by `JSON.deserializeUntyped`.
     * Returns one result per item, in the same order.
     * Throws StorageException when the batch could not be stored or signalled.
     */
    public static List<EventResult> receive(List<Object> items) {
        List<ArEventValidator.Check> checks = new List<ArEventValidator.Check>();
        for (Object item : items) {
            checks.add(ArEventValidator.check(item));
        }
        Set<String> customers = knownCustomers(checks);

        List<EventResult> results = new List<EventResult>();
        // One row per key: a repeat inside the batch must not reach the database twice.
        Map<String, AR_Event__c> rows = new Map<String, AR_Event__c>();
        Map<String, EventResult> newResults = new Map<String, EventResult>();
        for (Integer i = 0; i < items.size(); i++) {
            ArEventValidator.Check check = checks[i];
            EventResult result = new EventResult();
            result.index = i;
            result.eventId = check.eventId;
            results.add(result);

            if (check.problem != null) {
                reject(result, INVALID_PAYLOAD, check.problem);
            } else if (!customers.contains(check.customerId.toLowerCase())) {
                reject(result, UNKNOWN_CUSTOMER, 'No AR customer has this customerId');
            } else if (rows.containsKey(check.eventId)) {
                result.status = DUPLICATE;
                continue;
            } else {
                result.status = ACCEPTED;
                newResults.put(check.eventId, result);
            }
            AR_Event__c row = toRow(items[i], check, result);
            rows.put(row.Event_Key__c, row);
        }
        storeAndSignal(rows.values(), newResults);
        return results;
    }

    private static Set<String> knownCustomers(List<ArEventValidator.Check> checks) {
        Set<String> wanted = new Set<String>();
        for (ArEventValidator.Check check : checks) {
            if (check.problem == null) {
                wanted.add(check.customerId);
            }
        }
        Set<String> found = new Set<String>();
        for (Account customer : AccountSelector.selectByArCustomerIds(wanted)) {
            found.add(customer.AR_Customer_Id__c.toLowerCase());
        }
        return found;
    }

    private static void reject(EventResult result, String reason, String detail) {
        result.status = REJECTED;
        result.reason = reason;
        result.detail = detail;
    }

    private static AR_Event__c toRow(
        Object item,
        ArEventValidator.Check check,
        EventResult result
    ) {
        String payload = JSON.serialize(item);
        Boolean isNew = result.status == ACCEPTED;
        // A rejected event keeps its eventId free, so a corrected resend is processed. The hash
        // makes the same bad payload, sent again, land on the same row.
        String key = isNew
            ? check.eventId
            : REJECTED_KEY_PREFIX +
              EncodingUtil.convertToHex(Crypto.generateDigest('SHA-256', Blob.valueOf(payload)));
        return new AR_Event__c(
            Event_Key__c = key,
            Status__c = result.status,
            Reason__c = isNew ? null : (result.reason + ': ' + result.detail).left(255),
            Type__c = check.eventType?.left(40),
            Customer_Id__c = check.customerId?.left(40),
            Invoice_Number__c = check.invoiceNumber?.left(40),
            Sequence__c = check.sequence,
            Payload__c = payload.left(32768)
        );
    }

    // All or nothing: a row without its signal would be answered DUPLICATE on every retry and never
    // be applied.
    private static void storeAndSignal(
        List<AR_Event__c> rows,
        Map<String, EventResult> newResults
    ) {
        Savepoint beforeWrite = Database.setSavepoint();
        List<Database.SaveResult> stored = gateway.store(rows);
        List<AR_Signal__e> signals = new List<AR_Signal__e>();
        for (Integer i = 0; i < stored.size(); i++) {
            AR_Event__c row = rows[i];
            if (!stored[i].isSuccess()) {
                if (!isDuplicateKey(stored[i])) {
                    abandon(beforeWrite, stored[i]);
                }
                if (newResults.containsKey(row.Event_Key__c)) {
                    newResults.get(row.Event_Key__c).status = DUPLICATE;
                }
            } else if (row.Status__c == ACCEPTED) {
                signals.add(new AR_Signal__e(Event_Key__c = row.Event_Key__c));
            }
        }
        if (signals.isEmpty()) {
            return;
        }
        for (Database.SaveResult published : gateway.publish(signals)) {
            if (!published.isSuccess()) {
                abandon(beforeWrite, published);
            }
        }
    }

    private static Boolean isDuplicateKey(Database.SaveResult result) {
        return result.getErrors()[0].getStatusCode() == StatusCode.DUPLICATE_VALUE;
    }

    private static void abandon(Savepoint beforeWrite, Database.SaveResult failed) {
        Database.rollback(beforeWrite);
        Database.Error error = failed.getErrors()[0];
        throw new StorageException(error.getStatusCode() + ': ' + error.getMessage());
    }
}
